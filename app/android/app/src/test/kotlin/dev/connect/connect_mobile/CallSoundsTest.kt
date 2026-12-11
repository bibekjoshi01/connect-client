package dev.connect.connect_mobile

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.ToneGenerator
import android.os.Looper
import android.provider.Settings
import java.time.Duration
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.Implementation
import org.robolectric.annotation.Implements

@RunWith(RobolectricTestRunner::class)
@Config(manifest = Config.NONE, sdk = [33], shadows = [CallSoundsTest.Tone::class])
class CallSoundsTest {
    @Implements(ToneGenerator::class)
    class Tone {
        companion object { val digits = mutableListOf<Int>(); var releases = 0 }
        @Implementation fun __constructor__(stream: Int, volume: Int) { assertEquals(AudioManager.STREAM_DTMF, stream) }
        @Implementation fun startTone(kind: Int, duration: Int): Boolean { assertEquals(75, duration); digits.add(kind); return true }
        @Implementation fun stopTone() {}
        @Implementation fun release() { releases++ }
    }

    private class Output : ClipOutput {
        val played = mutableListOf<CallCue>()
        var stops = 0
        var completion: (() -> Unit)? = null
        override fun play(cue: CallCue, finished: () -> Unit) { played.add(cue); completion = finished }
        override fun stop() { stops++ }
    }
    private val context: Context get() = RuntimeEnvironment.getApplication()
    private val audio get() = shadowOf(context.getSystemService(AudioManager::class.java))
    private val id = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"

    @Before fun reset() {
        context.getSharedPreferences("sound_preferences", Context.MODE_PRIVATE).edit().clear().commit()
        Tone.digits.clear(); Tone.releases = 0
        context.getSystemService(AudioManager::class.java).ringerMode = AudioManager.RINGER_MODE_NORMAL
        Settings.System.putInt(context.contentResolver, Settings.System.DTMF_TONE_WHEN_DIALING, 1)
    }

    @Test fun confirmationIsDeduplicatedAndAnswerStopsProgress() {
        val output = Output(); val sounds = CallSounds(context, output)
        val ringing = SoundCall(id, "ringing", alerted = true)
        sounds.update(ringing, true, false)
        sounds.update(ringing, true, false)
        assertEquals(listOf(CallCue.RINGBACK), output.played)
        sounds.update(ringing.copy(phase = "accepted"), true, false)
        assertNotNull(audio.lastAbandonedAudioFocusRequest)
        audio.lastAudioFocusRequest.listener.onAudioFocusChange(AudioManager.AUDIOFOCUS_GAIN)
        assertEquals(1, output.played.size)
    }

    @Test fun requestedCuesFollowMediaVolumeAndACompletedCueRestoresTheVolumeControl() {
        for (cue in listOf(CallCue.CALLING, CallCue.RINGBACK, CallCue.ENDED, CallCue.CANCELLED, CallCue.NO_ANSWER)) {
            assertEquals(AudioManager.STREAM_MUSIC, cueAttributes(cue).volumeControlStream)
            assertEquals(AudioAttributes.ALLOW_CAPTURE_BY_NONE, cueAttributes(cue).allowedCapturePolicy)
            assertEquals(1f, cue.volume, 0f)
        }
        assertEquals(AudioManager.STREAM_VOICE_CALL, cueAttributes(CallCue.CONNECTED).volumeControlStream)

        val output = Output()
        var volumeChanges = 0
        val sounds = CallSounds(context, output, onVolumeStreamChanged = { volumeChanges++ })
        sounds.update(SoundCall(id, "ended", reason = "no_answer"), true, false)
        assertTrue(sounds.usesMediaVolume)
        output.completion!!.invoke()
        assertFalse(sounds.usesMediaVolume)
        assertEquals(2, volumeChanges)
    }

    @Test fun transientLossResumesOnlyUnexpiredLoopsAndPermanentLossCannotRestart() {
        val output = Output(); val sounds = CallSounds(context, output)
        val ringing = SoundCall(id, "ringing", alerted = true)
        sounds.update(ringing, true, false)
        val listener = audio.lastAudioFocusRequest.listener
        listener.onAudioFocusChange(AudioManager.AUDIOFOCUS_LOSS_TRANSIENT)
        listener.onAudioFocusChange(AudioManager.AUDIOFOCUS_GAIN)
        assertEquals(2, output.played.size)
        listener.onAudioFocusChange(AudioManager.AUDIOFOCUS_LOSS)
        listener.onAudioFocusChange(AudioManager.AUDIOFOCUS_GAIN)
        sounds.update(ringing.copy(phase = "ended", reason = "no_answer"), true, false)
        assertEquals(2, output.played.size)
    }

    @Test fun deniedFocusAndDisabledSoundsNeverPlayAndStaleCompletionCannotStopANewClip() {
        val output = Output(); val sounds = CallSounds(context, output)
        audio.setNextFocusRequestResponse(AudioManager.AUDIOFOCUS_REQUEST_FAILED)
        sounds.update(SoundCall(id, "ringing"), true, false)
        assertTrue(output.played.isEmpty())
        audio.setNextFocusRequestResponse(AudioManager.AUDIOFOCUS_REQUEST_GRANTED)
        sounds.update(SoundCall(id, "ringing", alerted = true), true, false)
        val oldCompletion = output.completion!!
        sounds.update(SoundCall(id, "connected", audioActive = true), true, true)
        val stops = output.stops
        oldCompletion()
        assertEquals(stops, output.stops)
        assertTrue(sounds.setting("call_sounds", false))
        sounds.update(SoundCall(id, "ended", reason = "hangup"), true, false)
        assertEquals(listOf(CallCue.RINGBACK, CallCue.CONNECTED), output.played)
        assertFalse(sounds.settings().getValue("call_sounds"))
    }

    @Test fun telecomTakesOverFromAnInterruptedCallingToneAndOwnsRingbackFocus() {
        val output = Output()
        val sounds = CallSounds(context, output)
        val ringing = SoundCall(id, "ringing")
        sounds.update(ringing, true, false)
        val request = audio.lastAudioFocusRequest
        request.listener.onAudioFocusChange(AudioManager.AUDIOFOCUS_LOSS_TRANSIENT)

        sounds.availability(true, true)
        assertEquals(listOf(CallCue.CALLING, CallCue.CALLING), output.played)
        assertNotNull(audio.lastAbandonedAudioFocusRequest)
        val stops = output.stops
        request.listener.onAudioFocusChange(AudioManager.AUDIOFOCUS_LOSS_TRANSIENT)
        assertEquals(stops, output.stops)
        sounds.update(ringing.copy(alerted = true), true, true)
        assertEquals(CallCue.RINGBACK, output.played.last())
        assertSame(request, audio.lastAudioFocusRequest)
    }

    @Test fun unavailableFocusWaitsForTelecomToAdmitTheCallBeforePlaying() {
        val output = Output()
        val sounds = CallSounds(context, output)
        audio.setNextFocusRequestResponse(AudioManager.AUDIOFOCUS_REQUEST_FAILED)
        val ringing = SoundCall(id, "ringing", alerted = true)
        sounds.update(ringing, true, false)
        val request = audio.lastAudioFocusRequest
        sounds.availability(true, false)
        assertTrue(output.played.isEmpty())

        sounds.availability(true, true)
        assertEquals(listOf(CallCue.RINGBACK), output.played)
        assertSame(request, audio.lastAudioFocusRequest)
    }

    @Test fun deadlinesStopLoopsWithoutInventingNoAnswerAndLiveAudioDoesNotRequestFocus() {
        val output = Output(); val sounds = CallSounds(context, output)
        sounds.update(SoundCall(id, "ringing", alerted = true, deadlineMs = System.currentTimeMillis() + 30000), true, false)
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofSeconds(30))
        assertEquals(listOf(CallCue.RINGBACK), output.played)
        assertNotNull(audio.lastAbandonedAudioFocusRequest)
        sounds.update(SoundCall(id, "ended", reason = "no_answer"), true, false)
        assertEquals(CallCue.NO_ANSWER, output.played.last())
        sounds.reset()
        val request = audio.lastAudioFocusRequest
        sounds.update(SoundCall("new", "connected", audioActive = true), true, true)
        assertSame(request, audio.lastAudioFocusRequest)
        assertEquals(CallCue.CONNECTED, output.played.last())
        sounds.reset()
    }

    @Test fun keypadUsesDtmfAndRespectsThePhoneAndAppPreferences() {
        val sounds = CallSounds(context, Output())
        for (digit in 0..9) sounds.digit(digit.toString(), true, false)
        assertEquals((0..9).toList(), Tone.digits)
        sounds.digit("9", false, false)
        sounds.digit("9", true, true)
        sounds.digit("not a digit", true, false)
        Settings.System.putInt(context.contentResolver, Settings.System.DTMF_TONE_WHEN_DIALING, 0)
        sounds.digit("9", true, false)
        Settings.System.putInt(context.contentResolver, Settings.System.DTMF_TONE_WHEN_DIALING, 1)
        context.getSystemService(AudioManager::class.java).ringerMode = AudioManager.RINGER_MODE_VIBRATE
        sounds.digit("9", true, false)
        context.getSystemService(AudioManager::class.java).ringerMode = AudioManager.RINGER_MODE_NORMAL
        sounds.setting("keypad_tones", false)
        sounds.digit("9", true, false)
        assertEquals(10, Tone.digits.size)
        sounds.reset()
        assertTrue(Tone.releases > 0)
    }
}
