package dev.connect.connect_mobile

import android.os.Handler
import android.os.Looper
import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage
import java.util.concurrent.CompletableFuture
import java.util.concurrent.TimeUnit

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
        // A short authenticated lookup can label the alert. Keep the callback
        // alive until the alert is posted and its receipt has been sent.
        val data = message.data
        if (data["kind"] == "incoming_call" &&
            message.originalPriority == RemoteMessage.PRIORITY_HIGH &&
            message.priority != RemoteMessage.PRIORITY_HIGH
        ) app.calls.recordPush("priority_lowered")
        val lookup = CompletableFuture<SystemCall?>()
        var requested = false
        if (data["kind"] == "incoming_call" && Looper.myLooper() != Looper.getMainLooper()) {
            val handedOff = handoff.run(timeoutMillis = 500) {
                requested = app.calls.requestIncomingLookup(data, lookup)
                if (requested) app.flutterEngine()
            }
            requested = handedOff && requested
        }
        val caller = if (requested) {
            try {
                lookup.get(CallSystem.CALLER_LOOKUP_MS, TimeUnit.MILLISECONDS)
            } catch (_: InterruptedException) {
                Thread.currentThread().interrupt()
                null
            } catch (_: Exception) {
                null
            }
        } else null
        var outcome = "presentation_failed"
        val completed = handoff.run {
            app.calls.finishIncomingLookup(lookup)
            outcome = app.calls.showPush(data, caller)
        }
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
