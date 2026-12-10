package dev.connect.connect_mobile

import android.app.NotificationManager
import android.content.Context
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.Ringtone
import android.media.RingtoneManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.VibrationAttributes
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager

/** Rings for the visible call UI using the phone's incoming-call preferences. */
internal class ForegroundIncomingRinger(context: Context, private val channelId: String) {
    private val notifications = context.getSystemService(NotificationManager::class.java)
    private val audio = context.getSystemService(AudioManager::class.java)
    private val app = context.applicationContext
    @Suppress("DEPRECATION")
    private val vibrator =
        if (Build.VERSION.SDK_INT >= 31) context.getSystemService(VibratorManager::class.java).defaultVibrator
        else context.getSystemService(Vibrator::class.java)
    private val main = Handler(Looper.getMainLooper())
    private var deadline = 0L
    private var ringtone: Ringtone? = null
    private var selectedSound: Uri? = null
    private var vibration: VibrationEffect? = null
    private val ringAttributes = AudioAttributes.Builder()
        .setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE)
        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
        .build()

    private val refresh = object : Runnable {
        override fun run() {
            val remaining = deadline - System.currentTimeMillis()
            if (remaining <= 0) {
                stop()
                return
            }
            val channel = notifications.getNotificationChannel(channelId)
            val filter = notifications.currentInterruptionFilter
            val allowed = channel != null && channel.importance >= NotificationManager.IMPORTANCE_DEFAULT &&
                notifications.areNotificationsEnabled() &&
                (filter == NotificationManager.INTERRUPTION_FILTER_ALL ||
                    (filter == NotificationManager.INTERRUPTION_FILTER_PRIORITY && channel.canBypassDnd()))
            val mode = audio.ringerMode
            val sound = channel?.sound?.takeUnless { it == Uri.EMPTY }
            setSound(sound.takeIf { allowed && mode == AudioManager.RINGER_MODE_NORMAL })
            val vibrate = allowed && mode != AudioManager.RINGER_MODE_SILENT &&
                (channel.shouldVibrate() || (mode == AudioManager.RINGER_MODE_VIBRATE && sound != null))
            val effect = when {
                !vibrate -> null
                Build.VERSION.SDK_INT >= 35 && channel.vibrationEffect != null ->
                    channel.vibrationEffect?.let {
                        if (Build.VERSION.SDK_INT >= 36) {
                            // A custom effect may already repeat.
                            runCatching { VibrationEffect.createRepeatingEffect(it) }.getOrDefault(it)
                        } else it
                    }
                else -> VibrationEffect.createWaveform(
                    channel.vibrationPattern ?: longArrayOf(0, 350, 750), 0,
                )
            }
            setVibration(effect)
            // A ringing call can outlast a ringtone or silencing/DND change.
            main.postDelayed(this, minOf(remaining, 1000L))
        }
    }

    fun start(until: Long) {
        if (deadline == until) return
        deadline = until
        main.removeCallbacks(refresh)
        refresh.run()
    }

    fun stop() {
        deadline = 0
        main.removeCallbacks(refresh)
        setSound(null)
        setVibration(null)
    }

    private fun setSound(uri: Uri?) {
        if (selectedSound != uri) {
            runCatching { ringtone?.stop() }
            ringtone = null
            selectedSound = uri
            if (uri != null) {
                ringtone = runCatching {
                    RingtoneManager.getRingtone(app, uri)?.apply {
                        audioAttributes = ringAttributes
                        if (Build.VERSION.SDK_INT >= 28) isLooping = true
                        play()
                    }
                }.getOrNull()
            }
        } else if (Build.VERSION.SDK_INT < 28) {
            runCatching { ringtone?.let { if (!it.isPlaying) it.play() } }
        }
    }

    @Suppress("DEPRECATION")
    private fun setVibration(effect: VibrationEffect?) {
        if (vibration == effect) return
        if (vibration != null) runCatching { vibrator.cancel() }
        vibration = effect
        if (effect == null) return
        runCatching {
            if (Build.VERSION.SDK_INT >= 33) {
                vibrator.vibrate(effect, VibrationAttributes.createForUsage(VibrationAttributes.USAGE_RINGTONE))
            } else {
                vibrator.vibrate(effect, ringAttributes)
            }
        }
    }
}
