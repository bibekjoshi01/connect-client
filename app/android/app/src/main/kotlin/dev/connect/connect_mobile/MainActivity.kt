package dev.connect.connect_mobile

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.os.Build
import android.os.Bundle
import android.os.PersistableBundle
import android.view.View
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.lang.ref.WeakReference
import kotlinx.coroutines.*

class MainActivity : FlutterActivity() {
    private val exports = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private var ringtoneExport: MethodChannel.Result? = null
    private val runtime
        get() = application as ConnectApplication

    override fun provideFlutterEngine(context: Context): FlutterEngine = runtime.flutterEngine()

    override fun shouldDestroyEngineWithHost(): Boolean = false

    @Suppress("DEPRECATION")
    internal fun exportRingtone(result: MethodChannel.Result) {
        if (ringtoneExport != null) { result.success(false); return }
        ringtoneExport = result
        try {
            startActivityForResult(
                Intent(Intent.ACTION_CREATE_DOCUMENT)
                    .addCategory(Intent.CATEGORY_OPENABLE)
                    .setType("audio/wav")
                    .putExtra(Intent.EXTRA_TITLE, "Connect.wav"),
                8103,
            )
        } catch (_: Exception) {
            ringtoneExport = null
            result.success(false)
        }
    }

    @Deprecated("Legacy Activity result API required by FlutterActivity")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != 8103) return
        val result = ringtoneExport ?: return
        val uri = data?.data
        if (resultCode != RESULT_OK || uri == null) {
            ringtoneExport = null
            result.success(null)
            return
        }
        exports.launch {
            val saved = withContext(Dispatchers.IO) {
                try {
                    contentResolver.openOutputStream(uri)?.use { output ->
                        resources.openRawResource(R.raw.connect_incoming_v1).use { it.copyTo(output) }
                    } != null
                } catch (_: Exception) { false }
            }
            if (ringtoneExport === result) {
                ringtoneExport = null
                result.success(saved)
            }
        }
    }

    override fun onDestroy() {
        exports.cancel()
        ringtoneExport?.success(null)
        ringtoneExport = null
        super.onDestroy()
    }

    override fun onStart() {
        super.onStart()
        runtime.calls.attach(this)
        runtime.audio?.attach(this)
    }

    override fun onStop() {
        runtime.audio?.onBackground()
        runtime.calls.detach(this)
        super.onStop()
    }

    override fun onNewIntent(intent: android.content.Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val verified = runtime.calls.intent(intent)
        showCallOverLock(verified && runtime.calls.currentId() == intent?.getStringExtra("call_id"))
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        runtime.audio?.permissionResult(requestCode, grantResults)
        runtime.calls.permissionResult(requestCode, grantResults)
    }

    internal fun showCallOverLock(verified: Boolean) {
        if (Build.VERSION.SDK_INT >= 27) {
            setShowWhenLocked(verified)
            setTurnScreenOn(verified)
        } else {
            @Suppress("DEPRECATION")
            val flags =
                WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                    WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON
            if (verified) window.addFlags(flags) else window.clearFlags(flags)
        }
    }

    private val isQaBuild: Boolean
        get() =
            packageName.endsWith(".qa") &&
                (applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        val verified = runtime.calls.intent(intent)
        showCallOverLock(verified && runtime.calls.currentId() == intent?.getStringExtra("call_id"))
        // Generated QA credentials must not enter the user's password manager.
        if (isQaBuild && Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            window.decorView.importantForAutofill =
                View.IMPORTANT_FOR_AUTOFILL_NO_EXCLUDE_DESCENDANTS
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        val host = WeakReference(this)
        val appContext = applicationContext
        val qa = isQaBuild
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "connect/privacy")
            .setMethodCallHandler { call, result ->
                if (call.method == "qaPrivacyStatus" && qa) {
                    val clipboard =
                        appContext.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                    result.success(
                        mapOf(
                            "focused" to (host.get()?.hasWindowFocus() == true),
                            "secure" to
                                (((host.get()?.window?.attributes?.flags ?: 0) and
                                    WindowManager.LayoutParams.FLAG_SECURE) != 0),
                            "sensitive" to
                                (clipboard.primaryClipDescription
                                    ?.extras
                                    ?.getBoolean("android.content.extra.IS_SENSITIVE") == true),
                        )
                    )
                    return@setMethodCallHandler
                }
                val text = call.arguments as? String
                if (call.method != "copyRecoveryCodes") {
                    result.notImplemented()
                } else if (text == null || text.length > 1024) {
                    result.error("invalid", "Invalid clipboard content", null)
                } else {
                    val clip = ClipData.newPlainText("Connect recovery codes", text)
                    clip.description.extras =
                        PersistableBundle().apply {
                            putBoolean("android.content.extra.IS_SENSITIVE", true)
                        }
                    (appContext.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager)
                        .setPrimaryClip(clip)
                    result.success(null)
                }
            }
    }
}
