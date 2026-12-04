package dev.connect.connect_mobile

internal object NativeVoice {
    init {
        System.loadLibrary("connect_audio")
    }

    @JvmStatic external fun create(ssrc: Long, sequence: Int, timestamp: Long): Long

    @JvmStatic external fun capture(handle: Long, pcm: ShortArray, muted: Boolean): ByteArray?

    @JvmStatic external fun receive(handle: Long, packet: ByteArray): Boolean

    @JvmStatic external fun playout(handle: Long): ShortArray?

    @JvmStatic external fun close(handle: Long)
}
