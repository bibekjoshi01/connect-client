package dev.connect.connect_mobile

import android.app.Activity
import android.content.Intent
import android.os.Bundle

/** System UI resolves the lock-screen flag before dispatching a notification action. */
class CallLaunchActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val app = application as ConnectApplication
        if (app.calls.canOpenCall(intent)) {
            startActivity(Intent(intent).setClass(this, MainActivity::class.java))
        }
        finish()
    }
}
