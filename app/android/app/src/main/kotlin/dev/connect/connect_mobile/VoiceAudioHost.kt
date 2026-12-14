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
import android.os.Build
import android.os.Handler
import android.os.SystemClock
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import java.nio.ByteBuffer
import kotlin.math.roundToInt
import android.os.Looper
import android.os.Process
import android.util.Log
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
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
    private val speechDetectionEnabled: () -> Boolean = { false },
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
    private val speechExecutor = ThreadPoolExecutor(1, 1, 0, TimeUnit.SECONDS, ArrayBlockingQueue(1))
    private val stateLock = Any()
    private val epoch = AtomicLong()
    private val starting = AtomicBoolean()
    @Volatile private var session: VoiceSession? = null
    @Volatile private var foreground = true
    @Volatile private var closed = false
    @Volatile private var startingId: String? = null
    private var permission: MethodChannel.Result? = null
    private var packetInFlight = false

    init {
        channel.setMethodCallHandler(::handle)
    }

    fun onForeground() {
        synchronized(stateLock) { foreground = true }
    }

    fun speechDetectionChanged() { session?.updateSpeechDetection() }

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

    // Keep backpressure at the native TLS queue, where capture can skip
    // unsent RTP before encryption. Dart acknowledges after the socket write.
    private fun drainPackets(id: String) {
        val current = session
        if (closed || current?.id != id || packetInFlight) return
        val packet = current.pollOutput() ?: return
        packetInFlight = true
        val generation = epoch.get()
        val timeout = Runnable {
            if (epoch.get() == generation && packetInFlight) stopCurrent("relay")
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
                                    MediaIdentity(origin, account),
                                    CallBinding(id, local, peer, origin),
                                    incoming,
                                    networkClass(),
                                    speechDetectionEnabled,
                                    speechExecutor,
                                    { openSpeechSpoofModel(context.assets) },
                                    { update ->
                                        if (epoch.get() == generation && session?.id == id) {
                                            emit(id, "speechDetection", mapOf(
                                                "score" to update.score,
                                                "unavailable" to update.unavailable,
                                                "input" to update.input?.name?.lowercase(),
                                            ))
                                        }
                                    },
                                    { comparison ->
                                        main.post {
                                            if (epoch.get() == generation && session?.id == id)
                                                emit(id, "security", mapOf("comparison" to comparison))
                                        }
                                    },
                                    { if (epoch.get() == generation) drainPackets(id) },
                                    { main.post { if (epoch.get() == generation) emit(id, "udpAudio", true) } },
                                    { quality -> main.post { if (epoch.get() == generation) emit(id, "quality", quality) } },
                                    {
                                        main.post {
                                            if (epoch.get() == generation && session?.id == id)
                                                stopCurrent("interrupted")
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
                        val accepted = if (call.method == "mediaReady") {
                            current.beginSecure(call.argument<String>("ice"))
                            false
                        } else current.receive(packet!!)
                        main.post { result.success(epoch.get() == generation && accepted) }
                    } catch (error: Exception) {
                        val causes = generateSequence<Throwable>(error) { it.cause }
                        val failure = if (causes.any { it is AudioStartFailure }) "audio_start" else "security"
                        Log.w("ConnectCalls", "Media initialization failed: $failure")
                        main.post {
                            if (epoch.get() == generation) {
                                stopCurrent(failure)
                            }
                            result.error(failure, "Unable to start call audio", null)
                        }
                    }
                }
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

    private fun networkClass(): String {
        val manager = context.getSystemService(ConnectivityManager::class.java)
        val capabilities = manager.getNetworkCapabilities(manager.activeNetwork)
        return when {
            capabilities?.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) == true -> "wifi"
            capabilities?.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) == true -> "mobile"
            else -> "other"
        }
    }

    private fun stopCurrent(error: String?) =
        synchronized(stateLock) {
            epoch.incrementAndGet()
            packetInFlight = false
            val old = session
            session = null
            old?.stopNow()
            if (old != null) {
                if (error != null) {
                    emit(old.id, "error", error)
                    if (error != "relay") system.audioFailed(old.id)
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
        speechExecutor.shutdown()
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
    private val incoming: Boolean,
    private val networkClass: String,
    private val speechDetectionEnabled: () -> Boolean,
    private val speechExecutor: ThreadPoolExecutor,
    private val speechModel: () -> SpeechSpoofModel,
    private val speechUpdate: (SpeechDetectionUpdate) -> Unit,
    private val authenticated: (String?) -> Unit,
    private val outputAvailable: () -> Unit,
    private val udpAudio: () -> Unit,
    private val quality: (Map<String, Any?>) -> Unit,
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
    private val speechLock = Any()
    private var speechDetection: CallSpeechDetection? = null
    private var ice = byteArrayOf()
    @Volatile private var datagram: DatagramVoice? = null
    private var path = "websocket"
    private var udpUsed = false
    private var sendingUdp = false
    private var lastUdpNotification = 0L
    private var pingID = 0
    private var pingSent = 0L
    private var lastEcho = -250L
    private var websocketRtt = -1
    private var rttTotal = 0L
    private var rttSamples = 0
    private val localSsrc = ssrc
    private val secure = EndpointTls(endpointEngine(identity.keys, incoming), binding,
        { packet -> check(queue.offer(packet)); postPump() },
        { comparison, profile ->
            handle = NativeVoice.create(ssrc, sequence, timestamp, profile)
            check(handle != 0L)
            authenticated(comparison)
            startAudio(profile)
            updateSpeechDetection()
            Log.i("ConnectCalls", "ConnectCalls media path: websocket")
            if (profile == OpusProfile.INTERACTIVE) startUdp()
        },
        { packet -> running && audioStarted && NativeVoice.receive(handle, packet) },
        ::callComparison,
        supportAdaptiveOpus = Build.VERSION.SDK_INT >= 29,
        feedback = { missing, jitter, _ ->
            check(NativeVoice.applyFeedback(handle, missing, jitter, activeRtt().coerceIn(-1, 4000)))
        },
        supportInteractive = true,
        control = ::mediaControl)
    @Volatile private var localMuted = false
    @Volatile private var osMuted = false

    init {
        try {
            capture = AndroidCapture()
            playback = AndroidPlayback()
        } catch (error: Exception) {
            release()
            throw error
        }
    }

    fun start() { running = true }

    fun updateSpeechDetection() {
        synchronized(speechLock) {
            val enabled = running && audioStarted && handle != 0L && speechDetectionEnabled()
            if (!enabled) {
                stopSpeechDetection()
                return
            }
            if (speechDetection != null) return
            lateinit var detector: CallSpeechDetection
            detector = CallSpeechDetection(handle, speechExecutor, speechModel) { update ->
                main.post {
                    synchronized(speechLock) {
                        if (speechDetection === detector && running) {
                            if (update.unavailable) detector.close()
                            speechUpdate(update)
                        }
                    }
                }
            }
            speechDetection = detector
            main.post {
                synchronized(speechLock) {
                    if (speechDetection === detector && running)
                        speechUpdate(SpeechDetectionUpdate(input = SpeechInputState.WAITING))
                }
            }
            try {
                detector.start()
            } catch (_: java.util.concurrent.RejectedExecutionException) {
                detector.close()
                main.post {
                    synchronized(speechLock) {
                        if (speechDetection === detector && running)
                            speechUpdate(SpeechDetectionUpdate(unavailable = true))
                    }
                }
            }
        }
    }

    private fun stopSpeechDetection() {
        val detector = speechDetection ?: return
        speechDetection = null
        detector.close()
        main.post {
            synchronized(speechLock) {
                if (speechDetection == null && running)
                    speechUpdate(SpeechDetectionUpdate())
            }
        }
    }

    @Synchronized fun beginSecure(config: String?) {
        check(running)
        ice = config?.toByteArray(Charsets.UTF_8)?.takeIf { it.size <= 1024 } ?: byteArrayOf()
        secure.begin()
    }

    private fun startUdp() {
        datagram = DatagramVoice(
            caller = !incoming,
            ssrc = localSsrc,
            ice = ice,
            onDescription = { description -> synchronized(this) {
                if (running && datagram != null) secure.sendControl(ICE_DESCRIPTION, description)
            } },
            onReady = { synchronized(this) {
                if (running && datagram != null) secure.sendControl(UDP_READY)
            } },
            onPacket = { packet ->
                val accepted = running && audioStarted && NativeVoice.receive(handle, packet)
                if (accepted) {
                    val now = SystemClock.elapsedRealtime()
                    if (now - lastUdpNotification >= 800) {
                        lastUdpNotification = now
                        udpAudio()
                    }
                }
            },
            onLost = { synchronized(this) {
                if (running && datagram != null) fallback("udp_closed")
            } },
        ).also { it.start() }
        ice = byteArrayOf()
    }

    private fun fallback(reason: String) {
        val previous = datagram ?: return
        datagram = null
        previous.close()
        Log.i("ConnectCalls", "ConnectCalls media fallback: $reason")
        if (reason != "peer_requested") secure.sendControl(USE_RELAY)
    }

    private fun mediaControl(kind: Int, payload: ByteArray) {
        val now = SystemClock.elapsedRealtime()
        when (kind) {
            ICE_DESCRIPTION -> datagram?.setDescription(payload)
            UDP_READY -> datagram?.peerReady()
            USE_RELAY -> fallback("peer_requested")
            MEDIA_PING -> if (now - lastEcho >= 250) {
                lastEcho = now
                secure.sendControl(MEDIA_PONG, payload)
            }
            MEDIA_PONG -> if (pingSent != 0L && ByteBuffer.wrap(payload).int == pingID) {
                websocketRtt = (now - pingSent).toInt().coerceIn(0, 4000)
                pingSent = 0
            }
        }
    }

    private fun activeRtt(): Int =
        if (sendingUdp) datagram?.rtt() ?: -1 else websocketRtt

    private fun mediaWindow(profile: OpusProfile) {
        if (profile == OpusProfile.INTERACTIVE) {
            if (datagram?.setupTimedOut() == true) fallback("udp_setup_timeout")
            pingSent = SystemClock.elapsedRealtime()
            secure.sendControl(MEDIA_PING, ByteBuffer.allocate(4).putInt(++pingID).array())
        }
        val stats = NativeVoice.quality(handle) ?: return
        val rtt = activeRtt()
        if (rtt in 0..4000) {
            rttTotal += rtt
            rttSamples++
        }
        val feedback = NativeVoice.takeFeedback(handle)
        if (feedback >= 0) secure.sendFeedback(feedback, stats[2], rtt.coerceIn(-1, 4000))
        val frames = stats[0]
        if (frames == 0) return
        val meanRtt = if (rttSamples > 0) (rttTotal / rttSamples).toInt() else null
        quality(mapOf(
            "network" to networkClass, "path" to path,
            "rtt_ms" to meanRtt, "jitter_ms" to stats[2],
            "loss_tenths" to (1000.0 * stats[1] / frames).roundToInt().coerceIn(0, 1000),
            "mos_tenths" to meanRtt?.let { estimateMos(it / 2.0 + stats[3] + 20, 100.0 * stats[4] / frames) },
        ))
    }

    private fun estimateMos(delay: Double, loss: Double): Int {
        val delayPenalty = .024 * delay + .11 * (delay - 177.3).coerceAtLeast(0.0)
        val impairment = 5 + 90 * loss / (loss + 10)
        val rating = (93.2 - delayPenalty - impairment).coerceIn(0.0, 100.0)
        return (10 * (1 + .035 * rating + .000007 * rating * (rating - 60) * (100 - rating)))
            .roundToInt().coerceIn(10, 45)
    }

    private fun startAudio(profile: OpusProfile) {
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
                            var framesSinceFeedback = 0
                            while (running) {
                                if (!capture!!.read(frame)) break
                                if (!running) break
                                val packet =
                                    NativeVoice.capture(handle, frame, localMuted || osMuted)
                                        ?: break
                                synchronized(this@VoiceSession) {
                                    if (running) {
                                        val udp = datagram
                                        val viaUdp = udp?.send(packet) == true
                                        if (viaUdp != sendingUdp) {
                                            sendingUdp = viaUdp
                                            val route = when {
                                                !viaUdp -> "websocket"
                                                udp?.relay == true -> "turn"
                                                else -> "udp"
                                            }
                                            Log.i("ConnectCalls", "ConnectCalls media path: $route")
                                            if (!viaUdp) path = "mixed"
                                            else if (!udpUsed) path = route
                                            udpUsed = udpUsed || viaUdp
                                            NativeVoice.resetNetworkEstimate(handle)
                                        }
                                        if (!viaUdp) sendRelayedAudio(packet)
                                        if (++framesSinceFeedback == OPUS_FEEDBACK_FRAMES) {
                                            framesSinceFeedback = 0
                                            mediaWindow(profile)
                                        }
                                    }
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
            if (running) outputAvailable()
        }
    }

    fun pollOutput(): ByteArray? = queue.poll()

    private fun sendRelayedAudio(packet: ByteArray) {
        // Keep capacity for TLS control traffic. RTP frames may be skipped
        // before encryption; once encrypted, TLS bytes must stay in order.
        if (queue.remainingCapacity() > 3) secure.send(packet)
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
        synchronized(speechLock) { stopSpeechDetection() }
        datagram?.close()
        queue.clear()
        capture?.stop()
        playback?.stop()
    }

    fun release() {
        stopNow()
        recording?.join(1000)
        playing?.join(1000)
        // The capture thread can be waiting for this monitor as it exits.
        // Join it before taking the lock so recovery can start promptly.
        synchronized(this) {
            capture?.release()
            playback?.release()
            capture = null
            playback = null
            datagram = null
            secure.close()
            if (handle != 0L) {
                NativeVoice.close(handle)
                handle = 0
            }
        }
    }
}
