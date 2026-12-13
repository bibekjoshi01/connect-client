package dev.connect.connect_mobile

import android.os.SystemClock
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicLong

internal object NativeUdp {
    init { System.loadLibrary("connect_audio") }
    @JvmStatic external fun create(caller: Boolean, ssrc: Long, config: ByteArray): Long
    @JvmStatic external fun description(handle: Long): ByteArray?
    @JvmStatic external fun connect(handle: Long, description: ByteArray): Boolean
    @JvmStatic external fun write(handle: Long, packet: ByteArray): Boolean
    @JvmStatic external fun read(handle: Long): ByteArray?
    @JvmStatic external fun rtt(handle: Long): Int
    @JvmStatic external fun relay(handle: Long): Boolean
    @JvmStatic external fun close(handle: Long)
}

/** The encrypted WebSocket remains available throughout ICE and fallback. */
internal class DatagramVoice(
    private val caller: Boolean,
    private val ssrc: Long,
    private val ice: ByteArray,
    private val onDescription: (ByteArray) -> Unit,
    private val onReady: () -> Unit,
    private val onPacket: (ByteArray) -> Unit,
    private val onLost: () -> Unit,
) {
    private val handle = AtomicLong()
    private val descriptions = ArrayBlockingQueue<ByteArray>(1)
    @Volatile private var stopped = false
    @Volatile private var localReadyAt = 0L
    @Volatile private var remoteReady = false
    @Volatile private var lastPacket = 0L
    private var sentAudio = false
    private var sendStartedAt = 0L
    private var retrySendAt = 0L
    @Volatile var relay = false
        private set

    fun start() {
        Thread({
            try {
                val id = NativeUdp.create(caller, ssrc, ice)
                if (id == 0L) return@Thread
                handle.set(id)
                if (stopped) return@Thread
                val local = NativeUdp.description(id) ?: return@Thread
                if (stopped) return@Thread
                onDescription(local)
                val remote = descriptions.poll(6, TimeUnit.SECONDS) ?: return@Thread
                if (stopped || remote.isEmpty() || !NativeUdp.connect(id, remote) || stopped) return@Thread
                relay = NativeUdp.relay(id)
                localReadyAt = SystemClock.elapsedRealtime()
                onReady()
                while (!stopped) {
                    val packet = NativeUdp.read(id) ?: break
                    if (stopped) break
                    // Authenticated packets can miss playout and still prove liveness.
                    lastPacket = SystemClock.elapsedRealtime()
                    onPacket(packet)
                }
            } catch (_: Exception) {
                // A failed UDP attempt never tears down the WebSocket call.
            } finally {
                handle.getAndSet(0).takeIf { it != 0L }?.let(NativeUdp::close)
                if (!stopped) {
                    stopped = true
                    onLost()
                }
            }
        }, "connect-ice").start()
    }

    fun setDescription(data: ByteArray) {
        if (!stopped) descriptions.offer(data)
    }

    fun peerReady() { remoteReady = true }

    // ICE and DTLS setup alone are not proof that protected media can make a
    // round trip. Keep relayed audio until the authenticated probe returns.
    fun readyToSend() = !stopped && localReadyAt != 0L && remoteReady && rtt() in 0..4000

    fun send(packet: ByteArray): Boolean {
        val now = SystemClock.elapsedRealtime()
        if (!readyToSend()) {
            sendStartedAt = 0
            return false
        }
        if (now < retrySendAt) return false
        if (sendStartedAt != 0L && now - maxOf(sendStartedAt, lastPacket) >= 2000) {
            pauseSending(now)
            return false
        }
        val id = handle.get()
        if (id != 0L && NativeUdp.write(id, packet)) {
            if (sendStartedAt == 0L) sendStartedAt = now
            sentAudio = true
            return true
        }
        pauseSending(now)
        return false
    }

    private fun pauseSending(now: Long) {
        sendStartedAt = 0
        retrySendAt = now + 1000
    }

    fun setupTimedOut(): Boolean {
        val now = SystemClock.elapsedRealtime()
        return !sentAudio && localReadyAt != 0L && now - localReadyAt > 4000 && !readyToSend()
    }

    fun rtt(): Int = handle.get().takeIf { it != 0L }?.let(NativeUdp::rtt) ?: -1

    fun close() {
        stopped = true
        descriptions.offer(byteArrayOf())
        val id = handle.getAndSet(0)
        if (id != 0L) Thread({ NativeUdp.close(id) }, "connect-ice-close").start()
    }
}
