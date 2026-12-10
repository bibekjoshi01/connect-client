package dev.connect.connect_mobile

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.content.Context
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.AudioTrack
import android.media.MediaRecorder
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.util.Log
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.ArrayDeque
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong

// Android owns device I/O/routing and endpoint TLS. Only ciphertext and public
// verification state cross the Flutter bridge; PCM and plaintext RTP stay native.
class VoiceAudioHost(
    private val context: Context,
    private val channel: MethodChannel,
    private val system: CallSystem,
) {
    private var activity: Activity? = null

    fun attach(host: Activity) {
        activity = host
        onForeground()
    }

    fun interrupt(id: String) {
        if (session?.id == id || startingId == id) stopCurrent("interrupted")
    }

    fun stopForCallEnd(id: String) {
        if (session?.id == id || startingId == id) stopCurrent(null)
    }

    fun systemMute(id: String, value: Boolean) {
        if (session?.id == id) {
            session?.systemMute(value)
            emit(id, "mute", value)
        }
    }

    private val main = Handler(Looper.getMainLooper())
    private val executor = ThreadPoolExecutor(1, 1, 0, TimeUnit.SECONDS, ArrayBlockingQueue(8))
    private val stateLock = Any()
    private val epoch = AtomicLong()
    private val starting = AtomicBoolean()
    @Volatile private var session: VoiceSession? = null
    @Volatile private var foreground = true
    @Volatile private var closed = false
    @Volatile private var startingId: String? = null
    private var permission: MethodChannel.Result? = null
    private var packetInFlight = false
    private val wireQueue = ArrayDeque<ByteArray>()

    init {
        channel.setMethodCallHandler(::handle)
    }

    fun onForeground() {
        synchronized(stateLock) { foreground = true }
    }

    fun onBackground() {
        synchronized(stateLock) {
            foreground = false
            activity = null
            if (session?.id?.let(system::hasCall) != true) stopCurrent("background")
        }
    }

    fun permissionResult(requestCode: Int, grants: IntArray) {
        if (requestCode != 8101) return
        val pending = permission
        permission = null
        pending?.success(
            foreground && grants.isNotEmpty() && grants[0] == PackageManager.PERMISSION_GRANTED
        )
    }

    private fun emit(id: String, name: String, value: Any) {
        if (!closed) channel.invokeMethod(name, mapOf("call_id" to id, "value" to value))
    }

    // One acknowledged platform message in flight. A stalled Dart isolate cannot
    // build an unbounded engine message queue or keep capture alive indefinitely.
    private fun emitPacket(id: String, packet: ByteArray) {
        if (closed || session?.id != id) return
        if (wireQueue.size >= 16) {
            stopCurrent("interrupted")
            return
        }
        wireQueue.add(packet)
        drainPackets(id)
    }

    private fun drainPackets(id: String) {
        if (closed || session?.id != id || packetInFlight || wireQueue.isEmpty()) return
        val packet = wireQueue.removeFirst()
        packetInFlight = true
        val generation = epoch.get()
        val timeout = Runnable {
            if (epoch.get() == generation && packetInFlight) stopCurrent("interrupted")
        }
        main.postDelayed(timeout, 2000)
        channel.invokeMethod(
            "packet",
            mapOf("call_id" to id, "value" to packet),
            object : MethodChannel.Result {
                override fun success(result: Any?) {
                    main.removeCallbacks(timeout)
                    if (epoch.get() == generation) {
                        packetInFlight = false
                        drainPackets(id)
                    }
                }

                override fun error(code: String, message: String?, details: Any?) {
                    main.removeCallbacks(timeout)
                    if (epoch.get() == generation) stopCurrent("interrupted")
                }

                override fun notImplemented() {
                    main.removeCallbacks(timeout)
                    if (epoch.get() == generation) stopCurrent("interrupted")
                }
            },
        )
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        if (closed) {
            result.error("unavailable", "Audio unavailable", null)
            return
        }
        if (call.method == "permission") {
            if (
                !foreground && session == null && system.currentId()?.let(system::hasCall) != true
            ) {
                result.success(false)
                return
            }
            if (
                context.checkSelfPermission(Manifest.permission.RECORD_AUDIO) ==
                    PackageManager.PERMISSION_GRANTED
            ) {
                result.success(true)
            } else if (permission != null) {
                result.error("busy", "Permission request in progress", null)
            } else {
                permission = result
                activity?.requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), 8101)
                    ?: run {
                        permission = null
                        result.success(false)
                    }
            }
            return
        }
        if (call.method == "identity") {
            val origin = call.argument<String>("origin")
            val account = call.argument<String>("account_id")
            val local = call.argument<String>("local_cidn")
            if (origin == null || account == null || local == null) {
                result.error("invalid", "Missing account identity", null)
                return
            }
            executor.execute {
                try {
                    val fingerprint = MediaIdentity(context, origin, account, local).fingerprint
                    main.post { result.success(fingerprint) }
                } catch (_: Exception) {
                    main.post { result.error("security", "Identity unavailable", null) }
                }
            }
            return
        }
        val id = call.argument<String>("call_id")
        if (id == null || !Regex("[0-9a-f-]{36}").matches(id)) {
            result.error("invalid", "Invalid audio call", null)
            return
        }
        when (call.method) {
            "start" -> {
                if (
                    (!foreground && !system.hasCall(id)) ||
                        context.checkSelfPermission(Manifest.permission.RECORD_AUDIO) !=
                            PackageManager.PERMISSION_GRANTED
                ) {
                    result.error("permission", "Microphone permission required", null)
                    return
                }
                val ssrc = call.argument<Number>("ssrc")?.toLong() ?: 0
                val sequence = call.argument<Number>("sequence")?.toInt() ?: -1
                val timestamp = call.argument<Number>("timestamp")?.toLong() ?: -1
                if (
                    ssrc !in 1..0xffffffffL ||
                        sequence !in 0..65535 ||
                        timestamp !in 0..0xffffffffL ||
                        session != null ||
                        !starting.compareAndSet(false, true)
                ) {
                    result.error("busy", "Audio unavailable", null)
                    return
                }
                val origin = call.argument<String>("origin")
                val account = call.argument<String>("account_id")
                val local = call.argument<String>("local_cidn")
                val peer = call.argument<String>("peer_cidn")
                val incoming = call.argument<Boolean>("incoming")
                if (origin == null || account == null || local == null || peer == null || incoming == null) {
                    starting.set(false)
                    result.error("invalid", "Missing call identity", null)
                    return
                }
                val generation = epoch.incrementAndGet()
                startingId = id
                system.prepareAudio(id) { prepared ->
                    if (!prepared) {
                        startingId = null
                        starting.set(false)
                        system.audioFailed(id)
                        result.error("unavailable", "Call audio unavailable", null)
                        return@prepareAudio
                    }
                    executor.execute {
                        var created: VoiceSession? = null
                        try {
                            created =
                                VoiceSession(
                                    id,
                                    ssrc,
                                    sequence,
                                    timestamp,
                                    MediaIdentity(context, origin, account, peer),
                                    CallBinding(id, local, peer, origin),
                                    incoming,
                                    { fingerprint, own, verified, comparison ->
                                        main.post {
                                            if (epoch.get() == generation && session?.id == id)
                                                emit(id, "security", mapOf("peer" to fingerprint, "local" to own, "verified" to verified, "comparison" to comparison))
                                        }
                                    },
                                    { packet -> emitPacket(id, packet) },
                                    {
                                        main.post {
                                            if (session?.id == id) stopCurrent("interrupted")
                                        }
                                    },
                                )
                            synchronized(stateLock) {
                                if (closed || !system.hasCall(id) || epoch.get() != generation)
                                    throw IllegalStateException()
                                session = created
                                created.systemMute(system.isMuted(id))
                                created.start()
                            }
                            main.post {
                                emit(id, "mute", system.isMuted(id))
                                result.success(system.isSpeaker(id))
                            }
                        } catch (error: Exception) {
                            Log.w("ConnectCalls", "Audio initialization failed: ${error.javaClass.simpleName}")
                            created?.stopNow()
                            created?.release()
                            if (session === created) session = null
                            main.post {
                                system.audioFailed(id)
                                result.error("unavailable", "Audio unavailable", null)
                            }
                        } finally {
                            startingId = null
                            starting.set(false)
                        }
                    }
                }
            }
            "mediaReady", "receive" -> {
                val current = session
                val packet = call.argument<ByteArray>("packet")
                if (current?.id != id || (call.method == "receive" && (packet == null || packet.size !in 1..MAX_CIPHER_BYTES))) {
                    result.success(false)
                    return
                }
                val generation = epoch.get()
                executor.execute {
                    try {
                        val accepted = if (call.method == "mediaReady") { current.beginSecure(); false } else current.receive(packet!!)
                        main.post { result.success(epoch.get() == generation && accepted) }
                    } catch (error: Exception) {
                        val causes = generateSequence<Throwable>(error) { it.cause }
                        val changed = causes.filterIsInstance<PeerKeyChanged>().firstOrNull()
                        val failure = if (causes.any { it is AudioStartFailure }) "audio_start" else "security"
                        Log.w("ConnectCalls", "Media initialization failed: $failure")
                        main.post {
                            if (epoch.get() == generation) {
                                if (changed != null) emit(id, "keyChanged", mapOf("peer" to changed.fingerprint, "local" to current.fingerprint))
                                stopCurrent(failure)
                            }
                            result.error(failure, "Unable to start call audio", null)
                        }
                    }
                }
            }
            "verifyPeer" -> {
                try {
                    val replace = call.argument<Boolean>("replace") == true
                    if (!replace) {
                        val current = session
                        check(current != null && current.id == id && current.matchesComparison(
                            call.argument<String>("fingerprint"), call.argument<String>("comparison")))
                    }
                    MediaIdentity(context, call.argument<String>("origin")!!,
                        call.argument<String>("account_id")!!, call.argument<String>("peer_cidn")!!)
                        .verify(call.argument<String>("fingerprint")!!, replace)
                    result.success(true)
                } catch (_: Exception) { result.error("security", "Unable to save peer identity", null) }
            }
            "mute" -> {
                val current = session
                if (current?.id != id) {
                    result.success(false)
                    return
                }
                current.mute(call.argument<Boolean>("muted") == true)
                result.success(true)
            }
            "speaker" -> {
                val current = session
                if (current?.id != id) {
                    result.error("unavailable", "Audio route unavailable", null)
                    return
                }
                system.route(id, call.argument<Boolean>("speaker") == true) { actual ->
                    if (actual == null) result.error("unavailable", "Audio route unavailable", null)
                    else result.success(actual)
                }
            }
            "stop" -> {
                if (session?.id == id || startingId == id) stopCurrent(null)
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun stopCurrent(error: String?) =
        synchronized(stateLock) {
            epoch.incrementAndGet()
            packetInFlight = false
            wireQueue.clear()
            val old = session
            session = null
            old?.stopNow()
            if (old != null) {
                if (error != null) {
                    emit(old.id, "error", error)
                    system.audioFailed(old.id)
                }
                executor.execute { old.release() }
            }
        }

    fun close() {
        stopCurrent(null)
        closed = true
        permission?.error("unavailable", "Audio unavailable", null)
        permission = null
        channel.setMethodCallHandler(null)
        executor.shutdown()
    }
}

private interface AudioCapture {
    fun read(frame: ShortArray): Boolean

    fun start()

    fun stop()

    fun release()
}

private class AudioStartFailure(cause: Exception) : Exception(cause)

private interface AudioPlayback {
    fun write(frame: ShortArray): Boolean

    fun start()

    fun stop()

    fun release()
}

// Permission is checked at the channel boundary; revocation is handled as an audio failure.
@SuppressLint("MissingPermission")
private class AndroidCapture : AudioCapture {
    private val record: AudioRecord

    init {
        val minimum =
            AudioRecord.getMinBufferSize(
                48000,
                AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT,
            )
        require(minimum > 0)
        record =
            AudioRecord.Builder()
                .setAudioSource(MediaRecorder.AudioSource.VOICE_COMMUNICATION)
                .setAudioFormat(
                    AudioFormat.Builder()
                        .setSampleRate(48000)
                        .setChannelMask(AudioFormat.CHANNEL_IN_MONO)
                        .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                        .build()
                )
                .setBufferSizeInBytes(maxOf(minimum, 1280))
                .build()
        if (record.state != AudioRecord.STATE_INITIALIZED) {
            record.release()
            error("Audio unavailable")
        }
    }

    override fun start() {
        record.startRecording()
        check(record.recordingState == AudioRecord.RECORDSTATE_RECORDING)
    }

    override fun read(frame: ShortArray): Boolean {
        var offset = 0
        while (offset < frame.size) {
            val count = record.read(frame, offset, frame.size - offset, AudioRecord.READ_BLOCKING)
            if (count <= 0) return false
            offset += count
        }
        return true
    }

    override fun stop() {
        try {
            record.stop()
        } catch (_: Exception) {}
    }

    override fun release() {
        record.release()
    }
}

private class AndroidPlayback : AudioPlayback {
    private val track: AudioTrack

    init {
        val minimum =
            AudioTrack.getMinBufferSize(
                48000,
                AudioFormat.CHANNEL_OUT_MONO,
                AudioFormat.ENCODING_PCM_16BIT,
            )
        require(minimum > 0)
        track =
            AudioTrack.Builder()
                .setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                        .build()
                )
                .setAudioFormat(
                    AudioFormat.Builder()
                        .setSampleRate(48000)
                        .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                        .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                        .build()
                )
                .setTransferMode(AudioTrack.MODE_STREAM)
                .setBufferSizeInBytes(maxOf(minimum, 640))
                .build()
        if (track.state != AudioTrack.STATE_INITIALIZED) {
            track.release()
            error("Audio unavailable")
        }
    }

    override fun start() {
        track.play()
    }

    override fun write(frame: ShortArray): Boolean {
        var offset = 0
        while (offset < frame.size) {
            val count = track.write(frame, offset, frame.size - offset, AudioTrack.WRITE_BLOCKING)
            if (count <= 0) return false
            offset += count
        }
        return true
    }

    override fun stop() {
        try {
            track.pause()
            track.flush()
        } catch (_: Exception) {}
    }

    override fun release() {
        track.release()
    }
}

private class VoiceSession(
    val id: String,
    ssrc: Long,
    sequence: Int,
    timestamp: Long,
    identity: MediaIdentity,
    binding: CallBinding,
    incoming: Boolean,
    private val authenticated: (String, String, Boolean, String?) -> Unit,
    private val captured: (ByteArray) -> Unit,
    private val interrupted: () -> Unit,
) {
    private var capture: AudioCapture? = null
    private var playback: AudioPlayback? = null
    @Volatile private var handle: Long = 0
    private var recording: Thread? = null
    private var playing: Thread? = null
    private val queue = ArrayBlockingQueue<ByteArray>(16)
    private val pump = AtomicBoolean()
    private val main = Handler(Looper.getMainLooper())
    @Volatile private var running = false
    @Volatile private var audioStarted = false
    val fingerprint = identity.fingerprint
    @Volatile private var peerFingerprint: String? = null
    @Volatile private var comparisonCode: String? = null
    private val secure = EndpointTls(endpointEngine(identity.keys, identity, incoming), binding, identity,
        { packet -> check(queue.offer(packet)); postPump() },
        { peer, verified, comparison ->
            peerFingerprint = peer
            comparisonCode = comparison
            authenticated(peer, fingerprint, verified, comparison)
            startAudio()
        },
        { packet -> running && audioStarted && NativeVoice.receive(handle, packet) },
        ::callComparison)
    @Volatile private var localMuted = false
    @Volatile private var osMuted = false

    init {
        try {
            capture = AndroidCapture()
            playback = AndroidPlayback()
            handle = NativeVoice.create(ssrc, sequence, timestamp)
            check(handle != 0L)
        } catch (error: Exception) {
            release()
            throw error
        }
    }

    fun start() { running = true }

    fun matchesComparison(peer: String?, code: String?): Boolean =
        running && code != null && code == comparisonCode && peer == peerFingerprint

    @Synchronized fun beginSecure() { check(running); secure.begin() }

    private fun startAudio() {
        check(running && !audioStarted)
        try {
            playback!!.start()
            capture!!.start()
        } catch (error: Exception) {
            throw AudioStartFailure(error)
        }
        audioStarted = true
        recording =
            Thread(
                    {
                        Process.setThreadPriority(Process.THREAD_PRIORITY_AUDIO)
                        try {
                            val frame = ShortArray(960)
                            while (running) {
                                if (!capture!!.read(frame)) break
                                if (!running) break
                                val packet =
                                    NativeVoice.capture(handle, frame, localMuted || osMuted)
                                        ?: break
                                synchronized(this@VoiceSession) {
                                    if (running) secure.send(packet)
                                }
                            }
                        } catch (_: Exception) {} finally {
                            if (running) interrupted()
                        }
                    },
                    "connect-capture",
                )
                .apply { start() }
        playing =
            Thread(
                    {
                        Process.setThreadPriority(Process.THREAD_PRIORITY_AUDIO)
                        try {
                            while (running) {
                                val frame = NativeVoice.playout(handle) ?: break
                                if (!playback!!.write(frame)) break
                            }
                        } catch (_: Exception) {} finally {
                            if (running) interrupted()
                        }
                    },
                    "connect-playback",
                )
                .apply { start() }
    }

    private fun postPump() {
        if (!pump.compareAndSet(false, true)) return
        main.post {
            pump.set(false)
            if (!running) {
                queue.clear()
                return@post
            }
            repeat(6) { queue.poll()?.let(captured) }
            if (queue.isNotEmpty()) postPump()
        }
    }

    fun mute(value: Boolean) {
        localMuted = value
        // Ciphertext is an ordered TLS stream; never discard already encrypted bytes.
    }

    fun systemMute(value: Boolean) {
        osMuted = value
        // Ciphertext is an ordered TLS stream; never discard already encrypted bytes.
    }

    @Synchronized fun receive(packet: ByteArray): Boolean = running && secure.receive(packet)

    fun stopNow() {
        running = false
        audioStarted = false
        queue.clear()
        capture?.stop()
        playback?.stop()
    }

    @Synchronized
    fun release() {
        stopNow()
        recording?.join(1000)
        playing?.join(1000)
        capture?.release()
        playback?.release()
        capture = null
        playback = null
        secure.close()
        if (handle != 0L) {
            NativeVoice.close(handle)
            handle = 0
        }
    }
}
