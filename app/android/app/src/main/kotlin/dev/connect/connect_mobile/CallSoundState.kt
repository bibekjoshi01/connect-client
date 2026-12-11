package dev.connect.connect_mobile

internal enum class CallCue(
    val resource: Int,
    val loop: Boolean = false,
    val usesMediaVolume: Boolean = false,
    val volume: Float = if (usesMediaVolume) 1f else .4f,
) {
    CALLING(R.raw.connect_calling, loop = true, usesMediaVolume = true),
    RINGBACK(R.raw.connect_ringback, loop = true, usesMediaVolume = true),
    CONNECTED(R.raw.connect_connected, volume = .28f),
    ENDED(R.raw.connect_ended, usesMediaVolume = true),
    CANCELLED(R.raw.connect_cancelled, usesMediaVolume = true),
    NO_ANSWER(R.raw.connect_no_answer, usesMediaVolume = true),
    BUSY(R.raw.connect_busy),
    UNAVAILABLE(R.raw.connect_unavailable),
    RECONNECTING(R.raw.connect_reconnecting, loop = true, volume = .3f),
}

internal data class SoundCall(
    val key: String,
    val phase: String,
    val incoming: Boolean = false,
    val alerted: Boolean = false,
    val audioActive: Boolean = false,
    val reconnecting: Boolean = false,
    val ending: Boolean = false,
    val reason: String? = null,
    val failed: Boolean = false,
    val deadlineMs: Long? = null,
)

internal sealed interface SoundDecision {
    data class Play(val key: String, val cue: CallCue, val deadlineMs: Long? = null) : SoundDecision
    data object Stop : SoundDecision
    data object Keep : SoundDecision
    data object Idle : SoundDecision
}

/** Only observed call state selects audio; sounds never advance a call or extend its deadline. */
internal class CallSoundState(private val now: () -> Long = System::currentTimeMillis) {
    private var key: String? = null
    private var cue: CallCue? = null
    private var ended = false
    private var hadAudio = false
    private var accepted = false
    private val retired = LinkedHashSet<String>()

    private fun retire(value: String?) {
        if (value == null) return
        retired.add(value)
        while (retired.size > 32) retired.remove(retired.first())
    }

    fun update(call: SoundCall?): SoundDecision {
        if (call == null) {
            retire(key)
            key = null
            cue = null
            ended = false
            hadAudio = false
            accepted = false
            return SoundDecision.Idle
        }
        val changedKey = call.key != key
        if (changedKey) {
            if (call.key in retired) return SoundDecision.Keep
            retire(key)
            key = call.key
            cue = null
            ended = false
            hadAudio = false
            accepted = false
        }
        if (ended) return SoundDecision.Keep
        hadAudio = hadAudio || (call.audioActive && call.phase == "connected")
        accepted = accepted || call.phase in setOf("accepted", "connected")
        // A deadline closes local ringing immediately, but only the server's
        // no_answer result selects that outcome cue. Do not mistake it for Cancel.
        if (call.ending && call.phase == "ringing" &&
            call.deadlineMs != null && call.deadlineMs <= now()) {
            cue = null
            return SoundDecision.Stop
        }
        val next =
            if (call.ending || call.phase == "ended") {
                ended = true
                when {
                    call.incoming && !hadAudio && !accepted && !call.ending -> null
                    call.failed -> CallCue.UNAVAILABLE
                    call.ending && call.phase in setOf("inviting", "ringing") -> CallCue.CANCELLED
                    call.ending -> CallCue.ENDED
                    call.reason == "cancelled" -> CallCue.CANCELLED
                    call.reason == "no_answer" -> CallCue.NO_ANSWER
                    call.reason in setOf("busy", "rejected") -> CallCue.BUSY
                    call.reason == "hangup" && !call.failed -> CallCue.ENDED
                    else -> CallCue.UNAVAILABLE
                }
            } else when {
                call.reconnecting -> CallCue.RECONNECTING
                call.audioActive && call.phase == "connected" -> CallCue.CONNECTED
                !call.incoming && call.phase == "ringing" && call.alerted -> CallCue.RINGBACK
                !call.incoming && call.phase in setOf("inviting", "ringing") -> CallCue.CALLING
                else -> null
            }
        if (next == cue && !changedKey) return SoundDecision.Keep
        cue = next
        return if (next == null) SoundDecision.Stop else SoundDecision.Play(call.key, next, call.deadlineMs)
    }

    fun reset() {
        key = null
        cue = null
        ended = false
        hadAudio = false
        accepted = false
        retired.clear()
    }
}
