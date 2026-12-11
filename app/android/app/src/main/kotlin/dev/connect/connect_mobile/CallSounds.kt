package dev.connect.connect_mobile

import android.content.Context
import android.app.NotificationManager
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaPlayer
import android.media.ToneGenerator
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings

internal interface ClipOutput {
    fun play(cue: CallCue, finished: () -> Unit)
    fun stop()
}

/** Packaged clips only. Async preparation is invalidated before releasing a player. */
internal class AndroidClipOutput(private val context: Context) : ClipOutput {
    private var player: MediaPlayer? = null

    override fun play(cue: CallCue, finished: () -> Unit) {
        stop()
        val created = try { MediaPlayer() } catch (_: Exception) { finished(); return }
        player = created
        try {
            created.setAudioAttributes(cueAttributes(cue))
            context.resources.openRawResourceFd(cue.resource).use {
                created.setDataSource(it.fileDescriptor, it.startOffset, it.length)
            }
            created.isLooping = cue.loop
            created.setVolume(cue.volume, cue.volume)
            created.setOnPreparedListener {
                if (player === created) {
                    try { created.start() } catch (_: Exception) { complete(created, finished) }
                }
            }
            created.setOnCompletionListener { complete(created, finished) }
            created.setOnErrorListener { _, _, _ -> complete(created, finished); true }
            created.prepareAsync()
        } catch (_: Exception) {
            complete(created, finished)
        }
    }

    private fun complete(expected: MediaPlayer, finished: () -> Unit) {
        if (player !== expected) return
        stop()
        finished()
    }

    override fun stop() {
        val old = player
        player = null
        try {
            old?.setOnPreparedListener(null)
            old?.setOnCompletionListener(null)
            old?.setOnErrorListener(null)
            old?.release()
        } catch (_: Exception) {}
    }
}

internal fun cueAttributes(cue: CallCue): AudioAttributes = AudioAttributes.Builder()
    .setUsage(if (cue.usesMediaVolume) AudioAttributes.USAGE_MEDIA else AudioAttributes.USAGE_VOICE_COMMUNICATION)
    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
    .apply {
        if (cue.usesMediaVolume && Build.VERSION.SDK_INT >= 29) {
            setAllowedCapturePolicy(AudioAttributes.ALLOW_CAPTURE_BY_NONE)
        }
    }
    .build()

/** Uses Telecom's focus when it owns the call and requests transient focus otherwise. */
internal class CallSounds(
    private val context: Context,
    private val output: ClipOutput = AndroidClipOutput(context),
    private val onVolumeStreamChanged: () -> Unit = {},
) {
    private val audio = context.getSystemService(AudioManager::class.java)
    private val notifications = context.getSystemService(NotificationManager::class.java)
    private val main = Handler(Looper.getMainLooper())
    private val prefs = context.getSharedPreferences("sound_preferences", Context.MODE_PRIVATE)
    private val state = CallSoundState()
    private var wanted: SoundDecision.Play? = null
        set(value) {
            val previous = usesMediaVolume
            field = value
            if (previous != usesMediaVolume) onVolumeStreamChanged()
        }
    val usesMediaVolume: Boolean get() = wanted?.cue?.usesMediaVolume == true
    private var focus: AudioFocusRequest? = null
    private var focusGeneration = 0
    private var playbackGeneration = 0
    private var paused = false
    private var eligible = false
    private var externalFocus = false
    private var blockedKey: String? = null
    private var expiry: Runnable? = null
    private var keypad: ToneGenerator? = null
    private val releaseKeypad = Runnable { stopKeypad() }

    fun settings(): Map<String, Boolean> = mapOf(
        "keypad_tones" to prefs.getBoolean("keypad_tones", true),
        "call_sounds" to prefs.getBoolean("call_sounds", true),
    )

    fun setting(name: String, enabled: Boolean): Boolean {
        if (name !in setOf("keypad_tones", "call_sounds")) return false
        if (!prefs.edit().putBoolean(name, enabled).commit()) return false
        if (name == "keypad_tones" && !enabled) stopKeypad()
        if (name == "call_sounds" && !enabled) stop()
        return true
    }

    fun digit(value: String, foreground: Boolean, hasCall: Boolean) {
        if (!foreground || hasCall || value.length != 1 || value[0] !in '0'..'9' ||
            !prefs.getBoolean("keypad_tones", true) || audio.ringerMode != AudioManager.RINGER_MODE_NORMAL ||
            notifications.currentInterruptionFilter in setOf(
                NotificationManager.INTERRUPTION_FILTER_NONE,
                NotificationManager.INTERRUPTION_FILTER_ALARMS,
                NotificationManager.INTERRUPTION_FILTER_PRIORITY,
            ) ||
            Settings.System.getInt(context.contentResolver, Settings.System.DTMF_TONE_WHEN_DIALING, 1) == 0) return
        try {
            main.removeCallbacks(releaseKeypad)
            val tone = keypad ?: ToneGenerator(AudioManager.STREAM_DTMF, 60).also { keypad = it }
            tone.startTone(ToneGenerator.TONE_DTMF_0 + (value[0] - '0'), 75)
            main.postDelayed(releaseKeypad, 110)
        } catch (_: Exception) { stopKeypad() }
    }

    fun stopKeypad() {
        main.removeCallbacks(releaseKeypad)
        try { keypad?.stopTone(); keypad?.release() } catch (_: Exception) {}
        keypad = null
    }

    fun availability(canPlay: Boolean, telecomOwnsFocus: Boolean) {
        val becameEligible = canPlay && !eligible
        val telecomTookFocus = telecomOwnsFocus && !externalFocus
        eligible = canPlay
        externalFocus = telecomOwnsFocus
        if (!canPlay) {
            stopKeypad()
            // Do not queue old outcome chirps to play when the app is reopened.
            if (wanted?.cue?.loop != true) wanted = null
            paused = wanted?.cue?.loop == true
            stopOutput()
            abandonFocus()
        } else {
            // Telecom takes focus as soon as it admits a dialing call.
            // Release our request and let the current cue use the call's focus.
            if (telecomTookFocus) abandonFocus()
            if ((becameEligible || telecomTookFocus) && paused) startWanted()
        }
    }

    fun update(call: SoundCall?, canPlay: Boolean, telecomOwnsFocus: Boolean) {
        eligible = canPlay
        externalFocus = telecomOwnsFocus
        when (val decision = state.update(call)) {
            is SoundDecision.Play -> {
                if (blockedKey != decision.key) blockedKey = null
                stop()
                val limit = if (decision.cue == CallCue.RECONNECTING) 8000L else 30000L
                val deadline = if (decision.cue.loop) {
                    val fallback = if (decision.key.startsWith("pending-")) 10000L else limit
                    minOf(decision.deadlineMs ?: (System.currentTimeMillis() + fallback),
                        System.currentTimeMillis() + limit)
                } else null
                wanted = decision.copy(deadlineMs = deadline)
                startWanted()
            }
            SoundDecision.Stop -> stop()
            SoundDecision.Idle -> stop()
            SoundDecision.Keep -> Unit
        }
    }

    private fun startWanted() {
        val request = wanted ?: return
        if (!eligible || !prefs.getBoolean("call_sounds", true) || blockedKey == request.key ||
            (request.deadlineMs != null && request.deadlineMs <= System.currentTimeMillis())) {
            stop()
            return
        }
        if (!externalFocus && focus == null) {
            val generation = ++focusGeneration
            val created = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT)
                .setAudioAttributes(cueAttributes(request.cue))
                .setOnAudioFocusChangeListener({ change ->
                    if (generation == focusGeneration) focusChanged(change)
                }, main).build()
            focus = created
            val granted = try {
                audio.requestAudioFocus(created) == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
            } catch (_: Exception) { false }
            if (!granted) {
                abandonFocus()
                // Telecom may already hold focus while registration completes.
                // Preserve a bounded loop for that handoff.
                if (request.cue.loop) paused = true else stop()
                return
            }
        }
        paused = false
        stopOutput()
        val generation = playbackGeneration
        if (request.deadlineMs != null) {
            expiry = Runnable {
                if (generation == playbackGeneration) stop()
            }.also { main.postDelayed(it, (request.deadlineMs - System.currentTimeMillis()).coerceAtLeast(0)) }
        }
        try {
            output.play(request.cue) {
                if (generation == playbackGeneration) stop()
            }
        } catch (_: Exception) { stop() }
    }

    private fun focusChanged(change: Int) {
        when (change) {
            AudioManager.AUDIOFOCUS_GAIN -> if (paused && wanted?.cue?.loop == true) startWanted()
            AudioManager.AUDIOFOCUS_LOSS -> {
                blockedKey = wanted?.key
                stop()
            }
            AudioManager.AUDIOFOCUS_LOSS_TRANSIENT,
            AudioManager.AUDIOFOCUS_LOSS_TRANSIENT_CAN_DUCK -> {
                if (wanted?.cue?.loop == true) {
                    paused = true
                    stopOutput()
                } else stop()
            }
        }
    }

    private fun stopOutput() {
        playbackGeneration++
        expiry?.let(main::removeCallbacks)
        expiry = null
        try { output.stop() } catch (_: Exception) {}
    }

    private fun abandonFocus() {
        focusGeneration++
        val old = focus
        focus = null
        if (old != null) {
            try { audio.abandonAudioFocusRequest(old) } catch (_: Exception) {}
        }
    }

    fun stopProgress() {
        if (wanted?.cue?.loop == true) stop()
    }

    private fun stop() {
        wanted = null
        paused = false
        stopOutput()
        abandonFocus()
    }

    fun reset() {
        stop()
        stopKeypad()
        state.reset()
        blockedKey = null
    }
}
