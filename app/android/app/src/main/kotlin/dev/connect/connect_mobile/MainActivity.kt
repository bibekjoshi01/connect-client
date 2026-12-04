package dev.connect.connect_mobile

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.pm.ApplicationInfo
import android.os.Build
import android.os.Bundle
import android.os.PersistableBundle
import android.view.WindowManager
import android.view.View
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var voiceAudio: VoiceAudioHost? = null

    override fun onStart() { super.onStart(); voiceAudio?.onForeground() }
    override fun onStop() { voiceAudio?.onBackground(); super.onStop() }
    override fun onDestroy() { voiceAudio?.close(); voiceAudio = null; super.onDestroy() }
    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        voiceAudio?.permissionResult(requestCode, grantResults)
    }

    private val isQaBuild: Boolean
        get() = packageName.endsWith(".qa") &&
            (applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        // Generated QA credentials must not enter the user's password manager.
        if (isQaBuild && Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            window.decorView.importantForAutofill = View.IMPORTANT_FOR_AUTOFILL_NO_EXCLUDE_DESCENDANTS
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        voiceAudio = VoiceAudioHost(this, MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "connect/audio"))
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "connect/privacy")
            .setMethodCallHandler { call, result ->
                if (call.method == "qaPrivacyStatus" && isQaBuild) {
                    val clipboard = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                    result.success(mapOf(
                        "focused" to hasWindowFocus(),
                        "secure" to ((window.attributes.flags and WindowManager.LayoutParams.FLAG_SECURE) != 0),
                        "sensitive" to (clipboard.primaryClipDescription?.extras
                            ?.getBoolean("android.content.extra.IS_SENSITIVE") == true),
                    ))
                    return@setMethodCallHandler
                }
                val text = call.arguments as? String
                if (call.method != "copyRecoveryCodes") {
                    result.notImplemented()
                } else if (text == null || text.length > 1024) {
                    result.error("invalid", "Invalid clipboard content", null)
                } else {
                    val clip = ClipData.newPlainText("Connect recovery codes", text)
                    clip.description.extras = PersistableBundle().apply {
                        putBoolean("android.content.extra.IS_SENSITIVE", true)
                    }
                    (getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager)
                        .setPrimaryClip(clip)
                    result.success(null)
                }
            }
    }
}
