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

    private val foregroundHandoff =
        PushHandoff(
            { Looper.myLooper() == Looper.getMainLooper() },
            { main.postDelayed(it, 1000) },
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
        // Presentation precedes the bounded receipt; no Flutter startup or mic.
        val data = message.data
        if (data["kind"] == "incoming_call" &&
            message.originalPriority == RemoteMessage.PRIORITY_HIGH &&
            message.priority != RemoteMessage.PRIORITY_HIGH
        ) app.calls.recordPush("priority_lowered")
        var preferInApp = false
        if (data["kind"] == "incoming_call") {
            handoff.run(timeoutMillis = 500) {
                preferInApp = app.calls.currentId() == null && app.calls.canShowInApp()
            }
        }
        // A foreground socket can deliver this call at the same time as FCM.
        // Give its in-app prompt priority while keeping a bounded push fallback.
        val delivery = if (preferInApp) foregroundHandoff else handoff
        var outcome = "presentation_failed"
        val completed = delivery.run { outcome = app.calls.showPush(data) }
        app.calls.recordPush(if (completed) outcome else "presentation_failed")
        if (completed && outcome == "notified") {
            // A bounded native HTTPS receipt completes within this FCM callback;
            // no account credentials, Flutter engine or microphone are involved.
            val receipt = app.calls.confirmPushAlert(data)
            if (receipt == CallAlertReceipt.Outcome.REJECTED) {
                val id = data["call_id"] ?: return
                handoff.run { app.calls.cancelUnverifiedHint(id) }
            }
        }
    }

    override fun onDeletedMessages() {
        // FCM gives no call ID here. Reopening still restores any live invite
        // through authenticated signaling.
        (application as ConnectApplication).calls.recordPush("delivery_dropped")
    }
}
