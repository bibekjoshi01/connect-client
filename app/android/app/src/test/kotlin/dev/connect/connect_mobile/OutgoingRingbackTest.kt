package dev.connect.connect_mobile

import android.content.Context
import android.media.AudioManager
import android.media.ToneGenerator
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
@Config(manifest = Config.NONE, sdk = [33], shadows = [OutgoingRingbackTest.Tone::class])
class OutgoingRingbackTest {
    @Implements(ToneGenerator::class)
    class Tone {
        companion object {
            var starts = 0
            var stops = 0
            var releases = 0
        }

        @Implementation
        fun __constructor__(stream: Int, volume: Int) {
            assertEquals(AudioManager.STREAM_VOICE_CALL, stream)
            assertTrue(volume in 1..100)
        }

        @Implementation
        fun startTone(kind: Int): Boolean {
            assertEquals(ToneGenerator.TONE_SUP_RINGTONE, kind)
            starts++
            return true
        }

        @Implementation
        fun stopTone() {
            stops++
        }

        @Implementation
        fun release() {
            releases++
        }
    }

    private val context: Context
        get() = RuntimeEnvironment.getApplication()

    private val audio
        get() = shadowOf(context.getSystemService(AudioManager::class.java))

    @Before
    fun reset() {
        Tone.starts = 0
        Tone.stops = 0
        Tone.releases = 0
    }

    @Test
    fun confirmationStartsOnceAndAcceptanceReleasesFocusAndTone() {
        val ringback = OutgoingRingback(context)
        ringback.update(false)
        assertEquals(0, Tone.starts)
        ringback.update(true)
        ringback.update(true)
        assertEquals(1, Tone.starts)
        assertEquals(
            AudioManager.AUDIOFOCUS_GAIN_TRANSIENT,
            audio.lastAudioFocusRequest.durationHint,
        )
        ringback.update(false)
        assertEquals(1, Tone.stops)
        assertEquals(1, Tone.releases)
        assertNotNull(audio.lastAbandonedAudioFocusRequest)
        audio.lastAudioFocusRequest.listener.onAudioFocusChange(AudioManager.AUDIOFOCUS_GAIN)
        assertEquals(1, Tone.starts)
    }

    @Test
    fun transientLossPausesAndPermanentLossCannotResumeEndedAudio() {
        val ringback = OutgoingRingback(context)
        ringback.update(true)
        val listener = audio.lastAudioFocusRequest.listener
        listener.onAudioFocusChange(AudioManager.AUDIOFOCUS_LOSS_TRANSIENT)
        assertEquals(1, Tone.releases)
        listener.onAudioFocusChange(AudioManager.AUDIOFOCUS_GAIN)
        assertEquals(2, Tone.starts)
        listener.onAudioFocusChange(AudioManager.AUDIOFOCUS_LOSS)
        listener.onAudioFocusChange(AudioManager.AUDIOFOCUS_GAIN)
        assertEquals(2, Tone.starts)
        assertEquals(2, Tone.releases)
    }

    @Test
    fun deniedFocusNeverPlaysOverOtherAudio() {
        audio.setNextFocusRequestResponse(AudioManager.AUDIOFOCUS_REQUEST_FAILED)
        val ringback = OutgoingRingback(context)
        ringback.update(true)
        assertEquals(0, Tone.starts)
        ringback.stop()
    }
}
