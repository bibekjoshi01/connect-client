package dev.connect.connect_mobile

import android.Manifest
import android.app.Activity
import android.app.ActivityManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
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
)

class CallSystem(private val app: ConnectApplication) {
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
    private var ringingHint: SystemCall? = null
    private var telecomActive = false
    private val sounds = CallSounds(app)
    private val receipts = CallAlertReceipt(app.getString(R.string.connect_api_origin))
    private var receiptAttempt: String? = null
    private var proximity: PowerManager.WakeLock? = null
    private var endpointType = CallEndpointCompat.TYPE_EARPIECE
    private val actionPrefs = app.getSharedPreferences("call_actions", Context.MODE_PRIVATE)
    private val terminal = ArrayDeque<String>()
    private val pushDiagnostics = app.getSharedPreferences("push_diagnostics", Context.MODE_PRIVATE)

    internal fun currentId() = current?.id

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

    fun attach(value: Activity) {
        activity = value
        sounds.availability(true, active)
        if (current != null) {
            (value as? MainActivity)?.showCallOverLock(true)
            value.volumeControlStream = AudioManager.STREAM_VOICE_CALL
        }
        channel?.invokeMethod("foreground", true)
    }

    fun detach(value: Activity) {
        if (activity === value) {
            activity = null
            sounds.availability(current != null, active)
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
                        sounds.update(null, activity != null || current != null, active)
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
                            active,
                        )
                        activity?.volumeControlStream = AudioManager.STREAM_VOICE_CALL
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
                        else
                            reportForegroundAlert(
                                update(
                                    SystemCall(
                                        id,
                                        (map["username"] as? String).orEmpty().take(32),
                                        (map["cidn"] as? String).orEmpty().take(10),
                                        map["incoming"] == true,
                                        state,
                                        (map["deadline_ms"] as? Number)?.toLong()
                                            ?: System.currentTimeMillis() + 30000,
                                        map["audio_active"] == true,
                                        alerted = map["alerted"] == true,
                                    )
                                ),
                                id,
                                map["alert_token"] as? String,
                            )
                        result.success(null)
                    }
                }
                "initialize" -> {
                    // A new Dart isolate has no retained consent. A hot restart
                    // must release the previous isolate's native call resources.
                    current?.let { end(it.id) }
                    sounds.reset()
                    result.success(activity != null)
                }
                "verifiedIdle" -> {
                    clearStalePushAlert()
                    result.success(null)
                }
                "isForeground" -> result.success(activity != null)
                "action" -> {
                    result.success(takeAction())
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

    private fun update(call: SystemCall): Boolean {
        if (!validId(call.id)) return false
        if (current?.id != call.id) {
            current?.let { end(it.id) }
            current = call
            receiptAttempt = null
            ready = CompletableDeferred()
            active = false
            telecomActive = false
            try {
                ContextCompat.startForegroundService(
                    app,
                    Intent(app, OngoingCallService::class.java),
                )
            } catch (error: Exception) {
                Log.w("ConnectCalls", "Call service start failed: ${error.javaClass.simpleName}")
                action(call.id, "platform_error")
                return false
            }
        } else current = call.copy(connectedAt = current!!.connectedAt)
        if (call.audioActive && current!!.connectedAt == 0L)
            current = current!!.copy(connectedAt = System.currentTimeMillis())
        activity?.volumeControlStream = AudioManager.STREAM_VOICE_CALL
        (activity as? MainActivity)?.showCallOverLock(true)
        val presented =
            try {
                manager.notify(ONGOING_ID, notification(current!!))
                manager.cancel(INCOMING_ID)
                manager.areNotificationsEnabled() &&
                    manager.getNotificationChannel(incomingChannelId)?.importance !=
                        NotificationManager.IMPORTANCE_NONE
            } catch (_: SecurityException) {
                false
            } catch (_: IllegalArgumentException) {
                Log.w("ConnectCalls", "Android rejected the call notification")
                false
            }
        if (call.state == "ringing" || call.state == "accepted")
            main.postDelayed(
                {
                    if (
                        current?.id == call.id &&
                            current?.state == call.state &&
                            System.currentTimeMillis() >= call.deadline
                    ) {
                        action(call.id, "end")
                        end(call.id)
                    }
                },
                (call.deadline - System.currentTimeMillis()).coerceIn(0, 120000),
            )
        return presented
    }

    private fun reportForegroundAlert(presented: Boolean, id: String, token: String?) {
        val call = current ?: return
        if (
            !presented ||
                call.id != id ||
                !call.incoming ||
                call.state != "ringing" ||
                call.alerted ||
                token == null ||
                receiptAttempt == id
        )
            return
        receiptAttempt = id
        scope.launch(Dispatchers.IO) { recordReceipt(receipts.confirm(id, token, call.deadline)) }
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

    fun cancelUnverifiedHint(id: String) {
        if (current?.id == id || ringingHint?.id != id) return
        ringingHint = null
        manager.cancel(INCOMING_ID)
        if (!terminal.contains(id)) {
            if (terminal.size >= 16) terminal.removeFirst()
            terminal.addLast(id)
        }
    }

    internal fun clearStalePushAlert() {
        // Ready can arrive just before a restored invite. Keep a live push alert
        // actionable until its deadline or a terminal hint.
        if (current != null || (ringingHint?.deadline ?: 0L) > System.currentTimeMillis()) return
        ringingHint = null
        manager.cancel(INCOMING_ID)
        (activity as? MainActivity)?.showCallOverLock(false)
    }

    internal fun serviceStarted(service: Service) {
        val call =
            current
                ?: run {
                    service.stopSelf()
                    return
                }
        try {
            val n = notification(call, forForegroundService = true)
            if (Build.VERSION.SDK_INT >= 29)
                service.startForeground(
                    ONGOING_ID,
                    n,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_PHONE_CALL,
                )
            else service.startForeground(ONGOING_ID, n)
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

    fun intent(intent: Intent?): Boolean {
        val id = intent?.getStringExtra("call_id") ?: return false
        if (!validId(id)) return false
        val nonce = intent.getStringExtra("action_nonce") ?: return false
        val expected = actionPrefs.getString(id, null) ?: return false
        if (!MessageDigest.isEqual(nonce.toByteArray(), expected.toByteArray())) return false
        val kind = intent.getStringExtra("call_action") ?: "open"
        if (kind !in setOf("open", "answer", "end")) return false
        queueAction(id, kind)
        channel?.invokeMethod("actionAvailable", null)
        if (kind == "end" && current?.id == id) end(id)
        return true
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
        if (ringingHint?.id == id) {
            ringingHint = null
            manager.cancel(INCOMING_ID)
        }
        if (current?.id != id) return
        current = null
        receiptAttempt = null
        activity?.volumeControlStream = AudioManager.USE_DEFAULT_STREAM_TYPE
        app.audio?.stopForCallEnd(id)
        (activity as? MainActivity)?.showCallOverLock(false)
        active = false
        telecomActive = false
        stopRingback()
        syncProximity()
        actionPrefs.edit().remove(id).apply()
        manager.cancel(INCOMING_ID)
        manager.cancel(ONGOING_ID)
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

    fun showPush(data: Map<String, String>): String {
        val id = data["call_id"] ?: return "invalid"
        if (!validId(id)) return "invalid"
        if (data["kind"] == "call_ended") {
            if (terminal.size >= 16) terminal.removeFirst()
            terminal.addLast(id)
            if (ringingHint?.id == id) {
                ringingHint = null
                manager.cancel(INCOMING_ID)
            }
            return "ended"
        }
        if (data["kind"] != "incoming_call") return "invalid"
        if (current != null || terminal.contains(id) || ringingHint?.id == id) return "ignored"
        val deadline =
            try {
                Instant.parse(data["deadline"]).toEpochMilli()
            } catch (_: Exception) {
                return "invalid"
            }
        if (deadline <= System.currentTimeMillis()) return "expired"
        if (deadline > System.currentTimeMillis() + 60000) return "invalid"
        // Provider wakeups carry no caller identity. Display only a generic
        // hint; authenticated signaling supplies the real name/CIDN afterward.
        val cidn = ""
        val name = "Connect"
        if (
            !manager.areNotificationsEnabled() ||
                manager.getNotificationChannel(incomingChannelId)?.importance ==
                    NotificationManager.IMPORTANCE_NONE
        )
            return "notifications_disabled"
        val call = SystemCall(id, name, cidn, true, "ringing", deadline)
        return try {
            manager.notify(INCOMING_ID, notification(call))
            ringingHint = call
            "notified"
        } catch (_: SecurityException) {
            "notifications_disabled"
        } catch (_: IllegalArgumentException) {
            Log.w("ConnectCalls", "Android rejected the incoming notification")
            "presentation_failed"
        }
    }

    internal fun notification(
        call: SystemCall,
        forForegroundService: Boolean = false,
    ): Notification {
        val incoming = call.incoming && call.state == "ringing"
        val fullScreen = incoming && (Build.VERSION.SDK_INT < 34 || manager.canUseFullScreenIntent())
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
        fun pending(action: String): PendingIntent =
            PendingIntent.getActivity(
                app,
                0,
                actionIntent(call.id, action),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        val builder =
            NotificationCompat.Builder(app, if (incoming) incomingChannelId else "connect_ongoing")
                .setSmallIcon(android.R.drawable.sym_call_incoming)
                .setContentTitle(person.name)
                .setContentText(
                    when {
                        incoming -> "Incoming Connect call"
                        call.state == "ringing" && call.alerted -> "Ringing…"
                        call.state == "ringing" -> "Calling…"
                        call.state == "connected" -> "Voice call"
                        else -> "Connecting…"
                    }
                )
                .setContentIntent(open)
                .setOngoing(true)
                .setCategory(NotificationCompat.CATEGORY_CALL)
                .setPriority(if (incoming) NotificationCompat.PRIORITY_HIGH else NotificationCompat.PRIORITY_LOW)
                .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
                .setOnlyAlertOnce(true)
        if (call.audioActive && call.connectedAt > 0)
            builder.setWhen(call.connectedAt).setUsesChronometer(true)
        if (incoming) {
            if (callStyle) {
                builder.setStyle(
                    NotificationCompat.CallStyle.forIncomingCall(
                        person,
                        pending("end"),
                        pending("answer"),
                    )
                )
            } else {
                builder.addAction(android.R.drawable.ic_menu_close_clear_cancel, "Decline", pending("end"))
                builder.addAction(android.R.drawable.sym_action_call, "Answer", pending("answer"))
            }
            builder.setTimeoutAfter((call.deadline - System.currentTimeMillis()).coerceIn(1, 30000))
            if (fullScreen) builder.setFullScreenIntent(open, true)
        } else if (callStyle) {
            builder.setStyle(NotificationCompat.CallStyle.forOngoingCall(person, pending("end")))
        } else {
            builder.addAction(android.R.drawable.ic_menu_close_clear_cancel, "End", pending("end"))
        }
        return builder.build().apply { if (incoming) flags = flags or Notification.FLAG_INSISTENT }
    }

    // Immutable PendingIntents bind notification consent to an unguessable private
    // nonce. Arbitrary extras sent to the exported launcher cannot answer a call.
    private fun actionIntent(id: String, action: String): Intent {
        val nonce =
            actionPrefs.getString(id, null)
                ?: UUID.randomUUID().toString().also {
                    actionPrefs.edit().clear().putString(id, it).apply()
                }
        return Intent(app, MainActivity::class.java)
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
        const val INCOMING_ID = 7101
        const val ONGOING_ID = 7102

        fun validId(id: String) = Regex("[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}").matches(id)
    }
}
