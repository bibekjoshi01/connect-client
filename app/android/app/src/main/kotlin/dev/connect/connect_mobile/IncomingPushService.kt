package dev.connect.connect_mobile

import android.os.Handler
import android.os.Looper
import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage

class IncomingPushService : FirebaseMessagingService() {
    private val main = Handler(Looper.getMainLooper())
    private val handoff =
        PushHandoff(
            { Looper.myLooper() == Looper.getMainLooper() },
            { main.post(it) },
            { main.removeCallbacks(it) },
        )

    override fun onNewToken(token: String) {
        handoff.run {
            val app = application as ConnectApplication
            app.flutterEngine()
            app.calls.pushTokenChanged()
        }
    }

    override fun onMessageReceived(message: RemoteMessage) {
        val app = application as ConnectApplication
        // Returning before this task runs releases FCM's process/wake protection.
        // Only native presentation happens here: no Flutter startup, network or mic.
        var outcome = "presentation_failed"
        val completed = handoff.run { outcome = app.calls.showPush(message.data) }
        app.calls.recordPush(if (completed) outcome else "presentation_failed")
    }
}
