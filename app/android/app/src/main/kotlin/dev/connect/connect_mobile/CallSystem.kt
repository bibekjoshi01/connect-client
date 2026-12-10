package dev.connect.connect_mobile

import android.Manifest
import android.app.Activity
import android.app.ActivityManager
import android.app.KeyguardManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.media.AudioManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.Settings
import android.telecom.DisconnectCause
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.Person
import androidx.core.content.ContextCompat
import androidx.core.telecom.CallAttributesCompat
import androidx.core.telecom.CallControlResult
import androidx.core.telecom.CallControlScope
import androidx.core.telecom.CallEndpointCompat
import androidx.core.telecom.CallsManager
import io.flutter.plugin.common.MethodChannel
import java.security.MessageDigest
import java.time.Instant
import java.util.UUID
import java.util.concurrent.CompletableFuture
import kotlinx.coroutines.*

internal data class SystemCall(
    val id: String,
    val name: String,
    val cidn: String,
    val incoming: Boolean,
    val state: String,
    val deadline: Long,
    val audioActive: Boolean = false,
    val connectedAt: Long = 0,
    val alerted: Boolean = false,
    val alertToken: String? = null,
)

class CallSystem(private val app: ConnectApplication) {
    private data class IncomingLookup(
        val id: String,
        val until: Long,
        val result: CompletableFuture<SystemCall?>,
    )

    private val main = Handler(Looper.getMainLooper())
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val manager = app.getSystemService(NotificationManager::class.java)
    private val incomingChannelId = IncomingCallChannel.create(app)
    private var channel: MethodChannel? = null
    private var activity: Activity? = null
    private var notificationsPermission: MethodChannel.Result? = null
    @Volatile private var current: SystemCall? = null
    private var control: CallControlScope? = null
    private var registration: Job? = null
    private var ready = CompletableDeferred<CallControlScope>()
    private var endpoints = emptyList<CallEndpointCompat>()
    private var speaker = false
    private var osMuted = false
    @Volatile private var active = false
    private var wake: PowerManager.WakeLock? = null
    private var pendingAction: Map<String, String>? = null
    private var telecomActive = false
    private val sounds = CallSounds(app)
    private val foregroundRinger = ForegroundIncomingRinger(app, incomingChannelId)
    private var ringInApp = false
    private val receipts = CallAlertReceipt(app.getString(R.string.connect_api_origin))
    private var receiptAttempt: String? = null
    private var serviceNotificationStarted = false
    private var proximity: PowerManager.WakeLock? = null
    private var endpointType = CallEndpointCompat.TYPE_EARPIECE
    private val actionPrefs = app.getSharedPreferences("call_actions", Context.MODE_PRIVATE)
    private val pushEnds = app.getSharedPreferences("call_push_ends", Context.MODE_PRIVATE)
    private var incomingLookup: IncomingLookup? = null
    private var ringingHint: SystemCall? = actionPrefs.getString("ringing_id", null)?.let { id ->
        val deadline = actionPrefs.getLong("ringing_deadline", 0)
        if (deadline > System.currentTimeMillis()) SystemCall(id, "Incoming call", "", true, "ringing", deadline)
        else null
    }
    private var screenCallId: String? = null
    private var notificationEnd: Pair<String, () -> Unit>? = null
    private val terminal = ArrayDeque<String>()
    private val pushDiagnostics = app.getSharedPreferences("push_diagnostics", Context.MODE_PRIVATE)

    internal fun currentId() = current?.id

    internal fun screenReady(id: String?) = id != null && current?.id == id && screenCallId == id

    internal fun canShowInApp() =
        activity != null && canShowCallerName()

    private fun canShowCallerName() =
        app.getSystemService(PowerManager::class.java).isInteractive &&
            !app.getSystemService(KeyguardManager::class.java).isKeyguardLocked

    internal fun serviceLost(id: String?) {
        if (id != null && current?.id == id) {
            app.audio?.interrupt(id)
            action(id, "platform_error")
            end(id)
        }
    }

    internal fun audioFailed(id: String) {
        if (current?.id != id) return
        action(id, "platform_error")
        end(id)
    }

    fun pushTokenChanged() {
        channel?.invokeMethod("pushTokenChanged", null)
    }

    init {
        ringingHint?.let {
            if (wasPushEnded(it.id)) clearHint(it.id) else expireHint(it)
        }
        prunePushEnds(pushEnds.edit()).apply()
        manager.cancel(7101) // Retire the separate push alert used by older builds.
        manager.createNotificationChannel(
            NotificationChannel(
                "connect_ongoing",
                "Active calls",
                NotificationManager.IMPORTANCE_LOW,
            )
        )
    }

    internal fun hasCall(id: String) = current?.id == id && active

    internal fun isMuted(id: String) = current?.id == id && osMuted

    internal fun isSpeaker(id: String) = current?.id == id && speaker

    private fun syncToneAvailability() {
        sounds.availability(activity != null || current != null, control != null)
    }

    fun attach(value: Activity) {
        activity = value
        syncToneAvailability()
        val id = current?.id
        if (value is MainActivity) {
            value.showCallOverLock(id != null || canOpenCall(value.intent), callScreenReady = screenReady(id))
        }
        if (id != null) value.volumeControlStream =
            if (ringInApp) AudioManager.STREAM_RING else AudioManager.STREAM_VOICE_CALL
        channel?.invokeMethod("foreground", true)
    }

    fun detach(value: Activity) {
        if (activity === value) {
            activity = null
            handOffIncomingRinging()
            syncToneAvailability()
            // A request outlived by its activity never gets a result; answer it so
            // Dart stops waiting and a later tap can show the dialog again.
            notificationsPermission?.success(false)
            notificationsPermission = null
            channel?.invokeMethod("foreground", false)
        }
    }

    fun bind(value: MethodChannel) {
        channel = value
        value.setMethodCallHandler { call, result ->
            when (call.method) {
                "keypad" -> {
                    val digit = call.argument<String>("digit").orEmpty()
                    sounds.digit(digit, activity != null, current != null)
                    result.success(null)
                }
                "soundSettings" -> result.success(sounds.settings())
                "setSoundSetting" -> {
                    val name = call.argument<String>("name").orEmpty()
                    val enabled = call.argument<Boolean>("enabled")
                    result.success(enabled != null && sounds.setting(name, enabled))
                }
                "clearSounds" -> {
                    sounds.reset()
                    result.success(null)
                }
                "soundState" -> {
                    val args = call.arguments as? Map<*, *>
                    val phase = args?.get("phase") as? String
                    val key = args?.get("key") as? String
                    if (phase == "idle") {
                        sounds.update(null, activity != null || current != null, control != null)
                        if (current == null) activity?.volumeControlStream = AudioManager.USE_DEFAULT_STREAM_TYPE
                        result.success(null)
                    } else if (args != null && key != null &&
                        (validId(key) || Regex("pending-[1-9][0-9]{0,9}").matches(key)) &&
                        phase in setOf("inviting", "ringing", "accepted", "connected", "ended")) {
                        sounds.update(
                            SoundCall(
                                key, phase!!,
                                incoming = args["incoming"] == true,
                                alerted = args["alerted"] == true,
                                audioActive = args["audio_active"] == true,
                                reconnecting = args["reconnecting"] == true,
                                ending = args["ending"] == true,
                                failed = args["failed"] == true,
                                reason = (args["reason"] as? String)?.take(32),
                                deadlineMs = (args["deadline_ms"] as? Number)?.toLong(),
                            ),
                            activity != null || current != null,
                            control != null,
                        )
                        activity?.volumeControlStream =
                            if (ringInApp) AudioManager.STREAM_RING else AudioManager.STREAM_VOICE_CALL
                        result.success(null)
                    } else result.error("invalid", "Invalid sound state", null)
                }
                "update" -> {
                    val map = call.arguments as? Map<*, *>
                    val id = map?.get("call_id") as? String
                    if (id == null || !validId(id)) {
                        result.error("invalid", "Invalid call", null)
                    } else {
                        val state = map["state"] as? String ?: "ended"
                        if (state == "ended") end(id)
                        else update(
                            SystemCall(
                                id,
                                displayName(map["display_name"])
                                    ?: (map["username"] as? String).orEmpty().take(32),
                                (map["cidn"] as? String).orEmpty().take(10),
                                map["incoming"] == true,
                                state,
                                (map["deadline_ms"] as? Number)?.toLong()
                                    ?: System.currentTimeMillis() + 30000,
                                map["audio_active"] == true,
                                alerted = map["alerted"] == true,
                                alertToken = map["alert_token"] as? String,
                            )
                        )
                        result.success(null)
                    }
                }
                "initialize" -> {
                    // A new Dart isolate has no retained consent. A hot restart
                    // must release the previous isolate's native call resources.
                    current?.let { end(it.id) }
                    screenCallId = null
                    sounds.reset()
                    result.success(activity != null)
                }
                "verifiedIdle" -> {
                    clearStalePushAlert()
                    result.success(null)
                }
                "isForeground" -> result.success(activity != null)
                "action" -> result.success(takeAction())
                "incomingLookup" -> result.success(incomingLookup?.let {
                    mapOf("call_id" to it.id, "until_ms" to it.until)
                })
                "incomingCallerDetails" -> {
                    val lookup = incomingLookup
                    val id = call.argument<String>("call_id")
                    val cidn = call.argument<String>("cidn")
                    val name = displayName(call.argument<String>("display_name"))
                    if (lookup != null && lookup.id == id && lookup.until > System.currentTimeMillis() &&
                        name != null && cidn != null && cidn.matches(Regex("[0-9]{10}"))) {
                        lookup.result.complete(SystemCall(lookup.id, name, cidn, true, "ringing", lookup.until))
                    }
                    result.success(null)
                }
                "callScreenReady" -> {
                    val id = call.arguments as? String
                    val activeCall = current
                    if (id != null && activeCall?.id == id) {
                        screenCallId = id
                        (activity as? MainActivity)?.showCallOverLock(true, callScreenReady = true)
                        restoreInAppRinging()
                        reportForegroundAlert(activeCall)
                    }
                    result.success(null)
                }
                "notificationEndFinished" -> {
                    finishNotificationEnd(call.arguments as? String)
                    result.success(null)
                }
                "notificationPermission" -> {
                    val host = activity
                    if (
                        Build.VERSION.SDK_INT < 33 ||
                            app.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
                                PackageManager.PERMISSION_GRANTED
                    )
                        result.success(true)
                    else if (host == null || notificationsPermission != null) result.success(false)
                    else {
                        notificationsPermission = result
                        host.requestPermissions(
                            arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                            8102,
                        )
                    }
                }
                "capabilities" ->
                    result.success(
                        mapOf(
                            "notifications" to manager.areNotificationsEnabled(),
                            "incoming_channel" to
                                (manager.getNotificationChannel(incomingChannelId)?.importance !=
                                    NotificationManager.IMPORTANCE_NONE),
                            "full_screen" to
                                (Build.VERSION.SDK_INT < 34 || manager.canUseFullScreenIntent()),
                            "full_screen_settings" to (Build.VERSION.SDK_INT >= 34),
                            "microphone" to (app.checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED),
                            "background_restricted" to
                                (Build.VERSION.SDK_INT >= 28 && app.getSystemService(ActivityManager::class.java).isBackgroundRestricted),
                            "push" to com.google.firebase.FirebaseApp.getApps(app).isNotEmpty(),
                        )
                    )
                "pushDiagnostics" -> result.success(pushDiagnostics.all)
                "pushToken" -> {
                    if (com.google.firebase.FirebaseApp.getApps(app).isEmpty()) result.success(null)
                    else
                        com.google.firebase.messaging.FirebaseMessaging.getInstance()
                            .token
                            .addOnSuccessListener { result.success(it) }
                            .addOnFailureListener { result.success(null) }
                }
                "fullScreenSettings" -> {
                    if (Build.VERSION.SDK_INT >= 34)
                        activity?.startActivity(
                            Intent(
                                Settings.ACTION_MANAGE_APP_USE_FULL_SCREEN_INTENT,
                                Uri.parse("package:${app.packageName}"),
                            )
                        )
                    result.success(null)
                }
                "notificationSettings" -> {
                    activity?.startActivity(
                        Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                            .putExtra(Settings.EXTRA_APP_PACKAGE, app.packageName)
                    )
                    result.success(null)
                }
                "appSettings" -> {
                    activity?.startActivity(
                        Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:${app.packageName}"))
                    )
                    result.success(null)
                }
                "ringtoneSettings" -> {
                    activity?.startActivity(
                        Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS)
                            .putExtra(Settings.EXTRA_APP_PACKAGE, app.packageName)
                            .putExtra(Settings.EXTRA_CHANNEL_ID, incomingChannelId)
                    )
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    fun permissionResult(code: Int, grants: IntArray) {
        if (code == 8102) {
            notificationsPermission?.success(
                grants.isNotEmpty() && grants[0] == PackageManager.PERMISSION_GRANTED
            )
            notificationsPermission = null
        }
    }

    private fun update(call: SystemCall) {
        if (!validId(call.id) || terminal.contains(call.id)) return
        val previous = current?.takeIf { it.id == call.id }
        if (previous == null) {
            current?.let { end(it.id) }
            if (ringingHint?.id != call.id) ringingHint?.let { clearHint(it.id) }
            receiptAttempt = null
            ready = CompletableDeferred()
            active = false
            telecomActive = false
            ringInApp = call.incoming && call.state == "ringing" && canShowInApp()
        }
        if (call.state != "ringing") {
            ringInApp = false
            foregroundRinger.stop()
        }
        val connectedAt = previous?.connectedAt ?: 0L
        val latest = call.copy(
            connectedAt = if (call.audioActive && connectedAt == 0L) System.currentTimeMillis() else connectedAt,
        )
        current = latest
        activity?.volumeControlStream =
            if (ringInApp) AudioManager.STREAM_RING else AudioManager.STREAM_VOICE_CALL
        (activity as? MainActivity)?.showCallOverLock(true, callScreenReady = screenReady(call.id))
        if (previous == null) {
            try {
                ContextCompat.startForegroundService(app, Intent(app, OngoingCallService::class.java))
            } catch (error: Exception) {
                Log.w("ConnectCalls", "Call service start failed: ${error.javaClass.simpleName}")
                action(call.id, "platform_error")
                end(call.id)
                return
            }
        } else if (serviceNotificationStarted) {
            // Updating a looping ringtone can silence it on some Android releases.
            // Repeat ringing snapshots have no visual changes to publish.
            if (previous.state != call.state || previous.audioActive != call.audioActive ||
                (ringInApp && previous.name != call.name) ||
                (!call.incoming && previous.alerted != call.alerted)) {
                updateServiceNotification(latest)
            }
            if (ringInApp) foregroundRinger.start(latest.deadline)
            reportForegroundAlert(latest)
        }
        if ((call.state == "ringing" || call.state == "accepted") &&
            (previous?.state != call.state || previous.deadline != call.deadline)) {
            main.postDelayed(
                {
                    if (
                        current?.id == call.id &&
                            current?.state == call.state &&
                            System.currentTimeMillis() >= current!!.deadline
                    ) {
                        action(call.id, "end")
                        end(call.id)
                    }
                },
                (call.deadline - System.currentTimeMillis()).coerceIn(0, 120000),
            )
        }
    }

    internal fun handOffIncomingRinging() {
        val call = current ?: return
        if (!ringInApp) return
        ringInApp = false
        foregroundRinger.stop()
        activity?.volumeControlStream = AudioManager.STREAM_VOICE_CALL
        if (serviceNotificationStarted && call.deadline > System.currentTimeMillis() &&
            updateServiceNotification(call)) {
            reportForegroundAlert(call)
        }
    }

    internal fun restoreInAppRinging() {
        val call = current ?: return
        if (ringInApp || !call.incoming || call.state != "ringing" ||
            !serviceNotificationStarted || !screenReady(call.id) || !canShowInApp() ||
            call.deadline <= System.currentTimeMillis()
        ) return
        ringInApp = true
        if (!updateServiceNotification(call)) {
            ringInApp = false
            return
        }
        activity?.volumeControlStream = AudioManager.STREAM_RING
        foregroundRinger.start(call.deadline)
    }

    private fun updateServiceNotification(call: SystemCall): Boolean =
        try {
            manager.notify(
                CALL_NOTIFICATION_ID,
                notification(call, forForegroundService = true, inApp = ringInApp),
            )
            true
        } catch (_: SecurityException) {
            Log.w("ConnectCalls", "Call notification permission changed")
            false
        } catch (_: IllegalArgumentException) {
            Log.w("ConnectCalls", "Android rejected the call notification update")
            false
        }

    private fun reportForegroundAlert(call: SystemCall) {
        val token = call.alertToken ?: return
        if (
            !call.incoming || call.state != "ringing" || call.alerted ||
                receiptAttempt == call.id ||
                (ringInApp && !screenReady(call.id)) ||
                (!ringInApp && (!serviceNotificationStarted || !manager.areNotificationsEnabled() ||
                    manager.getNotificationChannel(incomingChannelId)?.importance == NotificationManager.IMPORTANCE_NONE))
        ) return
        receiptAttempt = call.id
        scope.launch(Dispatchers.IO) { recordReceipt(receipts.confirm(call.id, token, call.deadline)) }
    }

    internal fun confirmPushAlert(data: Map<String, String>): CallAlertReceipt.Outcome? {
        val id = data["call_id"] ?: return null
        val token = data["alert_token"] ?: return null // Older backend; no fabricated receipt.
        val deadline =
            runCatching { Instant.parse(data["deadline"]).toEpochMilli() }.getOrNull()
                ?: return null
        return receipts.confirm(id, token, deadline).also { recordReceipt(it) }
    }

    private fun recordReceipt(outcome: CallAlertReceipt.Outcome) {
        recordPush(
            when (outcome) {
                CallAlertReceipt.Outcome.ACCEPTED -> "receipt_accepted"
                CallAlertReceipt.Outcome.REJECTED -> "receipt_rejected"
                CallAlertReceipt.Outcome.UNAVAILABLE -> "receipt_unavailable"
            }
        )
    }

    private fun rememberTerminal(id: String) {
        if (terminal.contains(id)) return
        if (terminal.size >= 16) terminal.removeFirst()
        terminal.addLast(id)
    }

    private fun wasPushEnded(id: String) =
        pushEnds.getLong(id, 0) > System.currentTimeMillis()

    private fun rememberPushEnd(id: String) {
        prunePushEnds(pushEnds.edit()).putLong(id, System.currentTimeMillis() + PUSH_WINDOW_MS).apply()
    }

    private fun prunePushEnds(editor: SharedPreferences.Editor): SharedPreferences.Editor {
        val now = System.currentTimeMillis()
        pushEnds.all.entries
            .sortedByDescending { it.value as? Long ?: 0L }
            .forEachIndexed { index, entry ->
                val until = entry.value as? Long ?: 0L
                if (until <= now || until > now + PUSH_WINDOW_MS || index >= 31) {
                    editor.remove(entry.key)
                }
            }
        return editor
    }

    private fun clearHint(id: String) {
        if (ringingHint?.id != id) return
        ringingHint = null
        if (pendingAction?.get("call_id") == id && pendingAction?.get("action") != "end") {
            pendingAction = null
        }
        actionPrefs.edit().remove("ringing_id").remove("ringing_deadline").apply()
        if (current?.id == id) return
        actionPrefs.edit().remove(id).apply()
        manager.cancel(CALL_NOTIFICATION_ID)
        if (current == null) (activity as? MainActivity)?.showCallOverLock(false)
    }

    fun cancelUnverifiedHint(id: String) {
        if (current?.id == id || ringingHint?.id != id) return
        clearHint(id)
        rememberTerminal(id)
        rememberPushEnd(id)
    }

    internal fun clearStalePushAlert() {
        // Ready may precede a restored invite. A live hint remains actionable.
        ringingHint?.takeIf { it.deadline <= System.currentTimeMillis() }?.let { clearHint(it.id) }
    }

    internal fun serviceStarted(service: Service) {
        val call =
            current
                ?: run {
                    service.stopSelf()
                    return
                }
        try {
            val n = notification(call, forForegroundService = true, inApp = ringInApp)
            if (Build.VERSION.SDK_INT >= 29)
                service.startForeground(
                    CALL_NOTIFICATION_ID,
                    n,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_PHONE_CALL,
                )
            else service.startForeground(CALL_NOTIFICATION_ID, n)
            serviceNotificationStarted = true
            if (ringInApp) foregroundRinger.start(call.deadline)
            reportForegroundAlert(call)
            val manager = CallsManager(service)
            manager.registerAppWithTelecom(CallsManager.CAPABILITY_BASELINE)
            if (registration != null) return
            registration =
                scope.launch {
                    try {
                        manager.addCall(
                            CallAttributesCompat(
                                displayName = call.name.ifEmpty { displayCidn(call.cidn) },
                                address = Uri.parse("connect:${call.cidn}"),
                                direction =
                                    if (call.incoming) CallAttributesCompat.DIRECTION_INCOMING
                                    else CallAttributesCompat.DIRECTION_OUTGOING,
                                callType = CallAttributesCompat.CALL_TYPE_AUDIO_CALL,
                                callCapabilities = 0,
                            ),
                            onAnswer = {
                                telecomActive = true
                                launchAnswer(call.id)
                            },
                            onDisconnect = {
                                action(call.id, "end")
                                end(call.id)
                            },
                            onSetActive = { telecomActive = true },
                            onSetInactive = {
                                action(call.id, "end")
                                end(call.id)
                            },
                        ) {
                            control = this
                            ready.complete(this)
                            if (current?.id == call.id) syncToneAvailability()
                            launch { availableEndpoints.collect { endpoints = it } }
                            launch {
                                currentCallEndpoint.collect {
                                    endpointType = it.type
                                    speaker = it.type == CallEndpointCompat.TYPE_SPEAKER
                                    syncProximity()
                                    channel?.invokeMethod(
                                        "route",
                                        mapOf("call_id" to call.id, "speaker" to speaker),
                                    )
                                }
                            }
                            launch {
                                isMuted.collect {
                                    osMuted = it
                                    app.audio?.systemMute(call.id, it)
                                }
                            }
                        }
                        if (current?.id == call.id) {
                            action(call.id, "platform_error")
                            end(call.id)
                        }
                    } catch (_: Exception) {
                        if (current?.id == call.id) {
                            action(call.id, "platform_error")
                            end(call.id)
                        }
                    }
                }
        } catch (_: Exception) {
            action(call.id, "platform_error")
            end(call.id)
        }
    }

    internal fun prepareAudio(id: String, done: (Boolean) -> Unit) {
        scope.launch {
            var stage = "telecom registration"
            val registration = ready
            try {
                val c = withTimeout(5000) { registration.await() }
                check(current?.id == id && ready === registration)
                stage = "telecom activation"
                val result =
                    if (telecomActive) CallControlResult.Success()
                    else if (current!!.incoming) c.answer(CallAttributesCompat.CALL_TYPE_AUDIO_CALL)
                    else c.setActive()
                check(result is CallControlResult.Success)
                check(current?.id == id && ready === registration)
                stage = "microphone service"
                OngoingCallService.promoteMicrophone(
                    id,
                    notification(current!!, forForegroundService = true),
                )
                telecomActive = true
                active = true
                stopRingback()
                syncProximity()
                stage = "wake lock"
                val power = app.getSystemService(PowerManager::class.java)
                if (wake == null)
                    wake =
                        power.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "connect:call").apply {
                            setReferenceCounted(false)
                            acquire(4 * 60 * 60 * 1000L)
                        }
                done(true)
            } catch (error: Exception) {
                Log.w("ConnectCalls", "Audio preparation failed at $stage: ${error.javaClass.simpleName}")
                done(false)
            }
        }
    }

    internal fun route(id: String, loud: Boolean, done: (Boolean?) -> Unit) {
        scope.launch {
            try {
                check(current?.id == id)
                val endpoint =
                    if (loud) endpoints.firstOrNull { it.type == CallEndpointCompat.TYPE_SPEAKER }
                    else
                        endpoints.firstOrNull {
                            it.type == CallEndpointCompat.TYPE_BLUETOOTH ||
                                it.type == CallEndpointCompat.TYPE_WIRED_HEADSET
                        } ?: endpoints.firstOrNull { it.type == CallEndpointCompat.TYPE_EARPIECE }
                check(endpoint != null)
                check(control?.requestEndpointChange(endpoint) is CallControlResult.Success)
                endpointType = endpoint.type
                speaker = endpoint.type == CallEndpointCompat.TYPE_SPEAKER
                syncProximity()
                done(speaker)
            } catch (_: Exception) {
                done(null)
            }
        }
    }

    private fun verifiedActionId(intent: Intent?): String? {
        val id = intent?.getStringExtra("call_id") ?: return null
        if (!validId(id)) return null
        val nonce = intent.getStringExtra("action_nonce")?.takeIf { it.length == 36 } ?: return null
        val expected = actionPrefs.getString(id, null) ?: return null
        if (!MessageDigest.isEqual(nonce.toByteArray(), expected.toByteArray())) return null
        val call = (current ?: ringingHint)?.takeIf { it.id == id } ?: return null
        if (call.state in setOf("ringing", "accepted") && call.deadline <= System.currentTimeMillis()) return null
        return id
    }

    internal fun canOpenCall(intent: Intent?): Boolean =
        intent?.getStringExtra("call_action") in setOf("open", "answer") && verifiedActionId(intent) != null

    fun intent(intent: Intent?): Boolean {
        if (!canOpenCall(intent)) return false
        val id = intent!!.getStringExtra("call_id")!!
        val kind = intent.getStringExtra("call_action")!!
        queueAction(id, kind)
        channel?.invokeMethod("actionAvailable", null)
        return true
    }

    internal fun notificationEnd(intent: Intent?, finish: () -> Unit): Boolean {
        val id = verifiedActionId(intent) ?: return false
        if (intent?.getStringExtra("call_action") != "end" || notificationEnd != null) return false

        val now = System.currentTimeMillis()
        val deadline = minOf(now + 8000, ringingHint?.takeIf { current == null }?.deadline ?: Long.MAX_VALUE)
        notificationEnd = id to finish
        pendingAction = mapOf("call_id" to id, "action" to "end", "wake_until_ms" to deadline.toString())
        rememberTerminal(id)
        rememberPushEnd(id)
        if (current?.id == id) end(id) else clearHint(id)
        channel?.invokeMethod("actionAvailable", null)
        main.postDelayed({ finishNotificationEnd(id) }, 9000)
        return true
    }

    private fun finishNotificationEnd(id: String?) {
        val result = notificationEnd ?: return
        if (result.first != id) return
        notificationEnd = null
        if (pendingAction?.get("call_id") == id) pendingAction = null
        result.second()
    }

    internal fun action(id: String, kind: String) {
        if (current?.id != id) return
        queueAction(id, kind)
        channel?.invokeMethod("actionAvailable", null)
    }

    // Full-screen/content intents may arrive after the Answer PendingIntent.
    // Opening the screen must never replace the user's explicit call action.
    private fun queueAction(id: String, kind: String) {
        val old = pendingAction
        if (old?.get("call_id") == id && actionPriority(old["action"]) > actionPriority(kind)) return
        pendingAction = mapOf("call_id" to id, "action" to kind)
    }

    private fun actionPriority(kind: String?) = when (kind) {
        "end", "platform_error" -> 3
        "answer" -> 2
        else -> 1
    }

    internal fun takeAction(): Map<String, String>? = pendingAction.also { pendingAction = null }

    private fun launchAnswer(id: String) {
        val intent =
            actionIntent(id, "answer")
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        try {
            app.startActivity(intent)
        } catch (_: Exception) {
            /* The existing call notification remains actionable. */
        }
    }

    private fun end(id: String) {
        clearHint(id)
        if (current?.id != id) return
        current = null
        serviceNotificationStarted = false
        ringInApp = false
        foregroundRinger.stop()
        screenCallId = null
        receiptAttempt = null
        activity?.volumeControlStream = AudioManager.USE_DEFAULT_STREAM_TYPE
        app.audio?.stopForCallEnd(id)
        (activity as? MainActivity)?.showCallOverLock(false)
        active = false
        telecomActive = false
        stopRingback()
        syncProximity()
        actionPrefs.edit().remove(id).apply()
        manager.cancel(CALL_NOTIFICATION_ID)
        if (wake?.isHeld == true) wake?.release()
        wake = null
        val old = control
        val oldJob = registration
        control = null
        registration = null
        scope.launch {
            try {
                old?.disconnect(DisconnectCause(DisconnectCause.LOCAL))
            } catch (_: Exception) {} finally {
                oldJob?.cancel()
            }
        }
        OngoingCallService.stopCall(id)
    }

    fun recordPush(outcome: String) {
        // Fixed local counters only. Never retain token, call, account or message data.
        if (
            outcome !in
                setOf(
                    "notified",
                    "ended",
                    "ignored",
                    "expired",
                    "invalid",
                    "notifications_disabled",
                    "presentation_failed",
                    "receipt_accepted",
                    "receipt_rejected",
                    "receipt_unavailable",
                    "priority_lowered",
                    "delivery_dropped",
                )
        )
            return
        Log.i("ConnectCalls", "Push: $outcome")
        synchronized(pushDiagnostics) {
            val count = pushDiagnostics.getInt(outcome, 0)
            pushDiagnostics
                .edit()
                .putInt(outcome, if (count == Int.MAX_VALUE) count else count + 1)
                .apply()
        }
    }

    internal fun requestIncomingLookup(
        data: Map<String, String>,
        result: CompletableFuture<SystemCall?>,
    ): Boolean {
        val id = data["call_id"]?.takeIf(::validId) ?: return false
        val deadline = pushDeadline(data) ?: return false
        val now = System.currentTimeMillis()
        if (data["kind"] != "incoming_call" || deadline <= now || deadline > now + PUSH_WINDOW_MS ||
            current != null || incomingLookup != null || ringingHint?.id == id ||
            wasPushEnded(id) || terminal.contains(id) || !canShowCallerName() ||
            !manager.areNotificationsEnabled()) return false
        incomingLookup = IncomingLookup(id, minOf(now + CALLER_LOOKUP_MS, deadline), result)
        channel?.invokeMethod("incomingLookupAvailable", null)
        return true
    }

    internal fun finishIncomingLookup(result: CompletableFuture<SystemCall?>) {
        if (incomingLookup?.result === result) incomingLookup = null
    }

    private fun pushDeadline(data: Map<String, String>) =
        runCatching { Instant.parse(data["deadline"]).toEpochMilli() }.getOrNull()

    private fun displayName(value: Any?) = (value as? String)?.trim()?.takeIf {
        it.isNotEmpty() && it.codePointCount(0, it.length) <= 64 && it.none(Char::isISOControl)
    }

    internal fun showPush(data: Map<String, String>, caller: SystemCall? = null): String {
        val id = data["call_id"] ?: return "invalid"
        if (!validId(id)) return "invalid"
        if (data["kind"] == "call_ended") {
            // A cancellation may arrive before the wakeup or before a cold
            // restart. Retain only its opaque call ID for the delivery window.
            rememberPushEnd(id)
            clearHint(id)
            return "ended"
        }
        if (data["kind"] != "incoming_call") return "invalid"
        if (current != null || terminal.contains(id) || wasPushEnded(id) || ringingHint?.id == id) return "ignored"
        val deadline = pushDeadline(data) ?: return "invalid"
        val now = System.currentTimeMillis()
        if (deadline <= now) return "expired"
        if (deadline > now + PUSH_WINDOW_MS) return "invalid"
        if (
            !manager.areNotificationsEnabled() ||
                manager.getNotificationChannel(incomingChannelId)?.importance ==
                    NotificationManager.IMPORTANCE_NONE
        )
            return "notifications_disabled"
        // A name can come only from the matching authenticated lookup.
        val verified = caller?.takeIf { it.id == id && canShowCallerName() }
        val call = SystemCall(id, verified?.name ?: "Incoming call", verified?.cidn.orEmpty(), true, "ringing", deadline)
        ringingHint?.let { clearHint(it.id) }
        return try {
            manager.notify(CALL_NOTIFICATION_ID, notification(call))
            ringingHint = call
            actionPrefs.edit().putString("ringing_id", id).putLong("ringing_deadline", deadline).apply()
            expireHint(call)
            "notified"
        } catch (_: SecurityException) {
            "notifications_disabled"
        } catch (_: IllegalArgumentException) {
            Log.w("ConnectCalls", "Android rejected the incoming notification")
            "presentation_failed"
        }
    }

    private fun expireHint(call: SystemCall) {
        main.postDelayed({ clearStalePushAlert() }, (call.deadline - System.currentTimeMillis()).coerceIn(0, PUSH_WINDOW_MS))
    }

    internal fun notification(
        call: SystemCall,
        forForegroundService: Boolean = false,
        inApp: Boolean = false,
    ): Notification {
        val incoming = call.incoming && call.state == "ringing"
        val interruptive = incoming && !inApp
        val fullScreen =
            interruptive && (Build.VERSION.SDK_INT < 34 || manager.canUseFullScreenIntent())
        // Android requires CallStyle to have a full-screen intent or belong
        // to a foreground service. A cold push must also ring without either.
        val callStyle = fullScreen || forForegroundService
        val person =
            Person.Builder()
                .setName(call.name.ifEmpty { displayCidn(call.cidn) })
                .setImportant(true)
                .build()
        val open =
            PendingIntent.getActivity(
                app,
                0,
                actionIntent(call.id, "open"),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        val pendingFlags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        val end = PendingIntent.getBroadcast(app, 0, actionIntent(call.id, "end"), pendingFlags)
        val answer = PendingIntent.getActivity(app, 0, actionIntent(call.id, "answer"), pendingFlags)
        val builder =
            NotificationCompat.Builder(app, if (interruptive) incomingChannelId else "connect_ongoing")
                .setSmallIcon(android.R.drawable.sym_call_incoming)
                .setContentTitle(person.name)
                .setContentText(
                    when {
                        incoming -> if (call.cidn.isEmpty()) "Connect" else "Incoming call"
                        call.state == "ringing" && call.alerted -> "Ringing…"
                        call.state == "ringing" -> "Calling…"
                        call.state == "connected" -> "Voice call"
                        else -> "Connecting…"
                    }
                )
                .setContentIntent(open)
                .setOngoing(true)
                .setCategory(NotificationCompat.CATEGORY_CALL)
                .setPriority(if (interruptive) NotificationCompat.PRIORITY_HIGH else NotificationCompat.PRIORITY_LOW)
                .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
                .setOnlyAlertOnce(!interruptive)
                .setSilent(inApp)
        if (call.audioActive && call.connectedAt > 0)
            builder.setWhen(call.connectedAt).setUsesChronometer(true)
        if (incoming) {
            if (callStyle) {
                builder.setStyle(
                    NotificationCompat.CallStyle.forIncomingCall(
                        person,
                        end,
                        answer,
                    )
                )
            } else {
                builder.addAction(android.R.drawable.ic_menu_close_clear_cancel, "Decline", end)
                builder.addAction(android.R.drawable.sym_action_call, "Answer", answer)
            }
            builder.setTimeoutAfter((call.deadline - System.currentTimeMillis()).coerceIn(1, 60000))
            if (fullScreen) builder.setFullScreenIntent(open, true)
        } else if (callStyle) {
            builder.setStyle(NotificationCompat.CallStyle.forOngoingCall(person, end))
        } else {
            builder.addAction(android.R.drawable.ic_menu_close_clear_cancel, "End", end)
        }
        return builder.build().apply { if (interruptive) flags = flags or Notification.FLAG_INSISTENT }
    }

    // Immutable PendingIntents bind notification consent to an unguessable private
    // nonce. Arbitrary extras sent to the exported launcher cannot answer a call.
    private fun actionIntent(id: String, action: String): Intent {
        val nonce =
            actionPrefs.getString(id, null)
                ?: UUID.randomUUID().toString().also {
                    actionPrefs.edit().clear().putString(id, it).apply()
                }
        val target = if (action == "end") CallActionReceiver::class.java else CallLaunchActivity::class.java
        return Intent(app, target)
            .setData(Uri.parse("connect-call://$id/$action"))
            .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
            .putExtra("call_id", id)
            .putExtra("call_action", action)
            .putExtra("action_nonce", nonce)
    }

    private fun displayCidn(cidn: String): String =
        if (Regex("[0-9]{10}").matches(cidn))
            "${cidn.take(3)}-${cidn.substring(3, 6)}-${cidn.takeLast(4)}"
        else cidn

    private fun stopRingback() {
        sounds.stopProgress()
    }

    private fun syncProximity() {
        val shouldLock = active && endpointType == CallEndpointCompat.TYPE_EARPIECE
        if (!shouldLock) {
            if (proximity?.isHeld == true) proximity?.release()
            proximity = null
            return
        }
        if (proximity != null) return
        val power = app.getSystemService(PowerManager::class.java)
        if (!power.isWakeLockLevelSupported(PowerManager.PROXIMITY_SCREEN_OFF_WAKE_LOCK)) return
        try {
            proximity =
                power
                    .newWakeLock(PowerManager.PROXIMITY_SCREEN_OFF_WAKE_LOCK, "connect:proximity")
                    .apply {
                        setReferenceCounted(false)
                        acquire(4 * 60 * 60 * 1000L)
                    }
        } catch (_: Exception) {
            proximity = null
        }
    }

    companion object {
        const val CALL_NOTIFICATION_ID = 7102
        internal const val CALLER_LOOKUP_MS = 1_800L
        private const val PUSH_WINDOW_MS = 60_000L

        fun validId(id: String) = Regex("[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}").matches(id)
    }
}
