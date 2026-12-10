package dev.connect.connect_mobile

import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.media.AudioAttributes
import android.media.RingtoneManager
import android.os.Build

/** Android owns ringing, vibration and user overrides, including silent channels. */
internal object IncomingCallChannel {
    const val ID = "connect_incoming_default_v2"
    const val LEGACY_ID = "connect_incoming"

    fun create(context: Context): String {
        val manager = context.getSystemService(NotificationManager::class.java)
        if (manager.getNotificationChannel(ID) != null) return ID
        val legacy = manager.getNotificationChannel(LEGACY_ID)
        if (legacy != null && !canMigrate(legacy, context)) {
            // Renaming is allowed; recreating a channel must never bypass user choices.
            legacy.name = "Incoming Calls"
            manager.createNotificationChannel(legacy)
            return LEGACY_ID
        }
        val channel = NotificationChannel(ID, "Incoming Calls", NotificationManager.IMPORTANCE_HIGH)
        channel.setSound(
            // Use the symbolic URI so later changes to the phone ringtone also apply.
            RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE),
            AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE)
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                .build(),
        )
        channel.enableVibration(true)
        manager.createNotificationChannel(channel)
        if (legacy != null) manager.deleteNotificationChannel(LEGACY_ID)
        return ID
    }

    private fun canMigrate(channel: NotificationChannel, context: Context): Boolean {
        // Older Android cannot tell us whether the sound was explicitly selected.
        if (Build.VERSION.SDK_INT < 30 || channel.hasUserSetSound() || channel.hasUserSetImportance()) {
            return false
        }
        val defaults = NotificationChannel(LEGACY_ID, "", NotificationManager.IMPORTANCE_HIGH)
        return channel.sound == ConnectRingtoneProvider.soundUri(context.packageName) &&
            channel.importance == NotificationManager.IMPORTANCE_HIGH &&
            channel.shouldVibrate() && channel.vibrationPattern == null &&
            channel.shouldShowLights() == defaults.shouldShowLights() &&
            channel.canBypassDnd() == defaults.canBypassDnd() &&
            channel.canShowBadge() == defaults.canShowBadge() &&
            channel.lockscreenVisibility == defaults.lockscreenVisibility
    }
}
