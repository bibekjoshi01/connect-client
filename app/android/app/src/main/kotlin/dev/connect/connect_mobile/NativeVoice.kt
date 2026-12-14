package dev.connect.connect_mobile

internal object NativeVoice {
    init {
        System.loadLibrary("connect_audio")
    }

    fun create(ssrc: Long, sequence: Int, timestamp: Long, profile: OpusProfile): Long =
        createPipeline(ssrc, sequence, timestamp, profile.ordinal)

    @JvmStatic private external fun createPipeline(ssrc: Long, sequence: Int, timestamp: Long, profile: Int): Long

    @JvmStatic external fun capture(handle: Long, pcm: ShortArray, muted: Boolean): ByteArray?

    fun receive(handle: Long, packet: ByteArray): Boolean =
        receiveAt(handle, packet, android.os.SystemClock.elapsedRealtimeNanos())

    @JvmStatic private external fun receiveAt(handle: Long, packet: ByteArray, arrival: Long): Boolean

    @JvmStatic external fun playout(handle: Long): ShortArray?

    internal const val SPEECH_FRAME_DECODED = 1L
    @JvmStatic external fun setSpeechAnalysis(handle: Long, enabled: Boolean): Long
    @JvmStatic external fun readSpeechFrame(
        handle: Long, generation: Long, pcm: ShortArray, metadata: LongArray,
    ): Boolean

    @JvmStatic external fun takeFeedback(handle: Long): Int

    @JvmStatic external fun applyFeedback(
        handle: Long, missingFrames: Int, jitter: Int = 0, rtt: Int = -1,
    ): Boolean

    @JvmStatic external fun resetNetworkEstimate(handle: Long)

    @JvmStatic external fun quality(handle: Long): IntArray?

    @JvmStatic external fun close(handle: Long)
}
