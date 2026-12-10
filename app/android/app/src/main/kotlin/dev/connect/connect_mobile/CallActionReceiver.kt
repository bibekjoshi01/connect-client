package dev.connect.connect_mobile

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/** An explicit notification action can reject or end a call without opening an Activity. */
class CallActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val app = context.applicationContext as ConnectApplication
        val delivery = goAsync()
        if (!app.calls.notificationEnd(intent, delivery::finish)) {
            delivery.finish()
            return
        }
        // Reuse the app's authenticated signaling controller, including on a cold tap.
        app.flutterEngine()
    }
}
