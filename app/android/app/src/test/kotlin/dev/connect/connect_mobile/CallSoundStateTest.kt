package dev.connect.connect_mobile

import org.junit.Assert.*
import org.junit.Test

class CallSoundStateTest {
    private val id = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"

    @Test fun callingIsDistinctFromConfirmedRingingAndConnection() {
        val state = CallSoundState()
        val ringing = SoundCall(id, "ringing")
        assertEquals(CallCue.CALLING, (state.update(ringing) as SoundDecision.Play).cue)
        assertEquals(SoundDecision.Keep, state.update(ringing))
        assertEquals(CallCue.RINGBACK, (state.update(ringing.copy(alerted = true)) as SoundDecision.Play).cue)
        assertEquals(SoundDecision.Stop, state.update(ringing.copy(phase = "accepted")))
        assertEquals(SoundDecision.Keep, state.update(ringing.copy(phase = "accepted", audioActive = true)))
        val connected = ringing.copy(phase = "connected", audioActive = true)
        assertEquals(CallCue.CONNECTED, (state.update(connected) as SoundDecision.Play).cue)
        assertEquals(SoundDecision.Keep, state.update(connected))
        assertEquals(CallCue.RECONNECTING, (state.update(connected.copy(audioActive = false, reconnecting = true)) as SoundDecision.Play).cue)
        assertEquals(CallCue.CONNECTED, (state.update(connected) as SoundDecision.Play).cue)
    }

    @Test fun noAnswerWaitsForServerAndDoesNotBecomeCancelAtDeadline() {
        val state = CallSoundState { 30000 }
        state.update(SoundCall(id, "ringing", alerted = true, deadlineMs = 30000))
        assertEquals(SoundDecision.Stop, state.update(SoundCall(id, "ringing", ending = true, deadlineMs = 30000)))
        val ended = SoundCall(id, "ended", reason = "no_answer")
        assertEquals(CallCue.NO_ANSWER, (state.update(ended) as SoundDecision.Play).cue)
        assertEquals(SoundDecision.Keep, state.update(ended))
        assertEquals(SoundDecision.Keep, state.update(ended.copy(reason = "cancelled")))
    }

    @Test fun incomingRingingAndWithdrawnInvitesDoNotDoubleRingOrChirp() {
        val state = CallSoundState()
        assertEquals(SoundDecision.Stop, state.update(SoundCall(id, "ringing", incoming = true)))
        assertEquals(SoundDecision.Keep, state.update(SoundCall(id, "ended", incoming = true, reason = "cancelled")))
        val next = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"
        assertEquals(CallCue.CALLING, (state.update(SoundCall(next, "ringing")) as SoundDecision.Play).cue)
        assertEquals(SoundDecision.Keep, state.update(SoundCall(id, "ringing", alerted = true)))
    }

    @Test fun earlyLocalCancelAndServerFailuresHaveTheirOwnOutcomes() {
        for ((reason, cue) in mapOf(
            "cancelled" to CallCue.CANCELLED,
            "hangup" to CallCue.ENDED,
            "busy" to CallCue.BUSY,
            "rejected" to CallCue.BUSY,
            "unavailable" to CallCue.UNAVAILABLE,
            "disconnected" to CallCue.UNAVAILABLE,
            "setup_timeout" to CallCue.UNAVAILABLE,
        )) {
            val state = CallSoundState()
            state.update(SoundCall("pending-1", "inviting"))
            assertEquals(cue, (state.update(SoundCall("pending-1", "ended", reason = reason)) as SoundDecision.Play).cue)
        }
        val state = CallSoundState()
        state.update(SoundCall(id, "ringing"))
        assertEquals(CallCue.CANCELLED, (state.update(SoundCall(id, "ringing", ending = true)) as SoundDecision.Play).cue)
        assertEquals(SoundDecision.Keep, state.update(SoundCall(id, "ended", reason = "disconnected")))
    }

    @Test fun acceptingAnIncomingCallAllowsAnAudioFailureCue() {
        val state = CallSoundState()
        state.update(SoundCall(id, "accepted", incoming = true))
        assertEquals(CallCue.UNAVAILABLE, (state.update(SoundCall(id, "ended", incoming = true, reason = "setup_timeout")) as SoundDecision.Play).cue)
    }
}
