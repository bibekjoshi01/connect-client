package dev.connect.connect_mobile

import kotlin.math.PI
import kotlin.math.sin
import org.junit.Assert.*
import org.junit.Test

class SpeechDetectionTest {
    @Test fun warnOnlyWithPersistentEvidenceAndClearWhenAudioChanges() {
        val policy = SpeechWarningPolicy(.85f)
        assertNull(policy.add(.95f, 200, hasRecentSpeech = true))
        assertNull(policy.add(.4f, 250, hasRecentSpeech = true))
        assertNull(policy.add(.87f, 300, hasRecentSpeech = true))
        assertNull(policy.add(.91f, 350, hasRecentSpeech = true))
        assertNull(policy.add(.95f, 400, hasRecentSpeech = false))
        assertEquals(96, policy.add(.96f, 450, hasRecentSpeech = true))
        assertEquals(96, policy.add(.69f, 500, hasRecentSpeech = true))
        assertNull(policy.add(.62f, 550, hasRecentSpeech = true))
        assertNull(policy.add(.95f, 600, hasRecentSpeech = true))
        policy.clear()
        assertNull(policy.add(.95f, 750, hasRecentSpeech = true))
    }

    @Test fun windowRequiresLoudEnoughDirectAudioAndRetainsExactModelShape() {
        val window = SpeechAnalysisWindow(64_600)
        val signal = ShortArray(960) { (8000 * sin(2 * PI * 350 * it / 48_000)).toInt().toShort() }
        repeat(202) { window.append(ShortArray(960), decoded = true) }
        assertFalse(window.eligible)
        repeat(202) { window.append(signal, decoded = false) }
        assertFalse(window.eligible)
        repeat(202) { window.append(signal, decoded = true) }
        assertTrue(window.eligible)
        val input = FloatArray(64_600)
        window.copyTo(input)
        assertTrue(input.any { it > .20f })
        assertTrue(input.all { it in -1f..1f })

        window.clear()
        repeat(201) { window.append(signal, decoded = true) }
        assertFalse(window.eligible)
        window.append(signal, decoded = true)
        assertTrue(window.eligible)
        assertTrue(window.hasRecentSpeech)
        repeat(100) { window.append(ShortArray(960), decoded = true) }
        assertTrue(window.eligible)
        assertFalse(window.hasRecentSpeech)
    }

    @Test fun recentSpeechCanIncludePausesWhenTheFullWindowIsEligible() {
        val window = SpeechAnalysisWindow(64_600)
        val signal = ShortArray(960) { (250 * sin(2 * PI * 350 * it / 48_000)).toInt().toShort() }
        val silence = ShortArray(960)
        repeat(81) { window.append(signal, decoded = true) }
        repeat(92) { window.append(silence, decoded = true) }
        repeat(29) { window.append(signal, decoded = true) }
        assertTrue(window.eligible)
        assertFalse(window.hasRecentSpeech)
        window.append(signal, decoded = true)
        assertTrue(window.hasRecentSpeech)
    }

    @Test fun shortAnalysisGapsPreserveTheWindowAndStillCountAgainstQuality() {
        val window = SpeechAnalysisWindow(48_000)
        val signal = ShortArray(960) { (8000 * sin(2 * PI * 350 * it / 48_000)).toInt().toShort() }
        assertEquals(SpeechInputState.WAITING, window.inputState)
        repeat(150) { window.append(signal, decoded = true) }
        assertEquals(SpeechInputState.CHECKING, window.inputState)
        assertTrue(window.bridgeGap(1))
        assertEquals(SpeechInputState.CHECKING, window.inputState)
        assertFalse(window.bridgeGap(10))
        repeat(3) { assertTrue(window.bridgeGap(8)) }
        assertEquals(SpeechInputState.INTERRUPTED, window.inputState)
    }
}
