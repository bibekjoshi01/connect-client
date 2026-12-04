package dev.connect.connect_mobile

import android.os.Handler
import android.os.Looper
import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage

class IncomingPushService : FirebaseMessagingService() {
    override fun onNewToken(token: String) {
        Handler(Looper.getMainLooper()).post {
            val app = application as ConnectApplication
            app.flutterEngine()
            app.calls.pushTokenChanged()
        }
    }

    override fun onMessageReceived(message: RemoteMessage) {
        // A push only displays a hint. The Flutter app authenticates and verifies
        // the live server invite before an Answer action can start a microphone.
        Handler(Looper.getMainLooper()).post {
            (application as ConnectApplication).calls.showPush(message.data)
        }
    }
}
