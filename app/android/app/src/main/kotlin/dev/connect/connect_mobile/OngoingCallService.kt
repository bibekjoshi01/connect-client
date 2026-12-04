package dev.connect.connect_mobile

import android.app.Notification
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder

class OngoingCallService : Service() {
    private var owner: String? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        instance = this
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

        fun promoteMicrophone(context: Context, notification: Notification) {
            val service = instance ?: throw IllegalStateException("Call service unavailable")
            if (Build.VERSION.SDK_INT >= 30)
                service.startForeground(
                    CallSystem.ONGOING_ID,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_PHONE_CALL or
                        ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE,
                )
        }
    }
}
