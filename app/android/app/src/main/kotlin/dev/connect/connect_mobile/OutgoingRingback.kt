package dev.connect.connect_mobile

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.ToneGenerator
import android.os.Handler
import android.os.Looper

/** Owns only pre-answer progress audio. Telecom/native voice own active audio. */
internal class OutgoingRingback(context: Context) {
    private val audio = context.getSystemService(AudioManager::class.java)
    private var wanted = false
    private var tone: ToneGenerator? = null
    private var focusHeld = false
    private val focus =
        AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT)
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION_SIGNALLING)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .build()
            )
            .setOnAudioFocusChangeListener(
                { change ->
                    when (change) {
                        AudioManager.AUDIOFOCUS_GAIN -> if (wanted) play()
                        AudioManager.AUDIOFOCUS_LOSS -> stop()
                        AudioManager.AUDIOFOCUS_LOSS_TRANSIENT,
                        AudioManager.AUDIOFOCUS_LOSS_TRANSIENT_CAN_DUCK -> releaseTone()
                    }
                },
                Handler(Looper.getMainLooper()),
            )
            .build()

    fun update(ringing: Boolean) {
        if (!ringing) {
            stop()
            return
        }
        if (wanted) return
        wanted = true
        try {
            focusHeld = audio.requestAudioFocus(focus) == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
            if (focusHeld) play()
        } catch (_: Exception) {
            stop()
        }
    }

    private fun play() {
        if (tone != null || !wanted) return
        try {
            tone =
                ToneGenerator(AudioManager.STREAM_VOICE_CALL, 80).also {
                    if (!it.startTone(ToneGenerator.TONE_SUP_RINGTONE)) {
                        it.release()
                        throw IllegalStateException("Progress audio unavailable")
                    }
                }
        } catch (_: Exception) {
            stop()
        }
    }

    private fun releaseTone() {
        tone?.stopTone()
        tone?.release()
        tone = null
    }

    fun stop() {
        wanted = false
        releaseTone()
        if (focusHeld) {
            focusHeld = false
            audio.abandonAudioFocusRequest(focus)
        }
    }
}
