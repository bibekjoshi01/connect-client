package dev.connect.connect_mobile

import android.app.Notification
import android.app.Service
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder

class OngoingCallService : Service() {
    private var owner: String? = null
    private var latestStartId = 0

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        instance = this
        latestStartId = startId
        owner = (application as ConnectApplication).calls.currentId()
        (application as ConnectApplication).calls.serviceStarted(this)
        return START_NOT_STICKY
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onDestroy() {
        if (instance === this) {
            instance = null
            (application as ConnectApplication).calls.serviceLost(owner)
        }
        super.onDestroy()
    }

    companion object {
        private var instance: OngoingCallService? = null

        fun stopCall(id: String) {
            val service = instance ?: return
            if (service.owner == id) service.stopSelfResult(service.latestStartId)
        }

        fun promoteMicrophone(id: String, notification: Notification) {
            val service = instance ?: throw IllegalStateException("Call service unavailable")
            check(service.owner == id) { "Call service owner changed" }
            if (Build.VERSION.SDK_INT >= 30)
                service.startForeground(
                    CallSystem.CALL_NOTIFICATION_ID,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_PHONE_CALL or
                        ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE,
                )
        }
    }
}
