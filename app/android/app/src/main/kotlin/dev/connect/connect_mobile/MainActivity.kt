package dev.connect.connect_mobile

import android.app.KeyguardManager
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.pm.ApplicationInfo
import android.os.Build
import android.os.Bundle
import android.os.PersistableBundle
import android.os.PowerManager
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.ProgressBar
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.lang.ref.WeakReference

class MainActivity : FlutterActivity() {
    private val runtime
        get() = application as ConnectApplication

    private var lockedCallCover: FrameLayout? = null
    private var callWindowAllowed = false
    private val coveredViews = mutableMapOf<View, Int>()

    override fun provideFlutterEngine(context: Context): FlutterEngine = runtime.flutterEngine()

    override fun shouldDestroyEngineWithHost(): Boolean = false

    override fun onStart() {
        super.onStart()
        runtime.calls.attach(this)
        runtime.audio?.attach(this)
    }

    override fun onResume() {
        super.onResume()
        runtime.calls.restoreInAppRinging()
    }

    override fun onPause() {
        if (isKeyguardLocked() || !getSystemService(PowerManager::class.java).isInteractive) {
            runtime.calls.handOffIncomingRinging()
        }
        super.onPause()
    }

    override fun onStop() {
        runtime.audio?.onBackground()
        runtime.calls.detach(this)
        super.onStop()
        if (!isKeyguardLocked()) removeLockedCallCover()
    }

    override fun onNewIntent(intent: android.content.Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleCallIntent()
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

    private fun handleCallIntent() {
        if (runtime.calls.intent(intent)) {
            showCallOverLock(
                allowed = true,
                callScreenReady = runtime.calls.screenReady(intent.getStringExtra("call_id")),
            )
        }
    }

    private fun isKeyguardLocked() = getSystemService(KeyguardManager::class.java).isKeyguardLocked

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus && !isKeyguardLocked()) removeLockedCallCover()
    }

    internal fun showCallOverLock(allowed: Boolean, callScreenReady: Boolean = false) {
        val wasAllowed = callWindowAllowed
        callWindowAllowed = allowed
        val locked = isKeyguardLocked()
        // Cover Flutter while it restores the call route, and while Android is
        // bringing the keyguard back after the call. The dialer stays private.
        if (locked && !callScreenReady) {
            if (allowed || wasAllowed || lockedCallCover != null) showLockedCallCover()
        } else if (callScreenReady && lockedCallCover != null) {
            val cover = lockedCallCover ?: return
            cover.postOnAnimation {
                if (lockedCallCover === cover && callWindowAllowed &&
                    runtime.calls.screenReady(runtime.calls.currentId())) removeLockedCallCover()
            }
        } else {
            removeLockedCallCover()
        }
        if (Build.VERSION.SDK_INT >= 27) {
            setShowWhenLocked(allowed)
            setTurnScreenOn(allowed)
        } else {
            @Suppress("DEPRECATION")
            val flags =
                WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                    WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON
            if (allowed) window.addFlags(flags) else window.clearFlags(flags)
        }
    }

    private fun showLockedCallCover() {
        if (lockedCallCover != null) return
        val cover = FrameLayout(this).apply {
            setBackgroundColor(0xFF151B26.toInt())
            isClickable = true
            isFocusable = true
            addView(ProgressBar(this@MainActivity).apply { contentDescription = "Opening call" },
                FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.CENTER))
        }
        val content = findViewById<ViewGroup>(android.R.id.content)
        for (index in 0 until content.childCount) {
            val view = content.getChildAt(index)
            coveredViews[view] = view.importantForAccessibility
            view.importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
        }
        addContentView(cover, ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
        lockedCallCover = cover
    }

    private fun removeLockedCallCover() {
        val cover = lockedCallCover ?: return
        (cover.parent as? ViewGroup)?.removeView(cover)
        lockedCallCover = null
        coveredViews.forEach { (view, importance) -> view.importantForAccessibility = importance }
        coveredViews.clear()
    }

    private val isQaBuild: Boolean
        get() =
            packageName.endsWith(".qa") &&
                (applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        handleCallIntent()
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
