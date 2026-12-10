package dev.connect.connect_mobile

import java.nio.ByteBuffer
import java.security.MessageDigest
import java.security.AlgorithmParameters
import java.security.cert.CertificateException
import java.security.cert.X509Certificate
import java.security.interfaces.ECPublicKey
import java.security.spec.ECGenParameterSpec
import java.security.spec.ECParameterSpec
import javax.net.ssl.KeyManager
import javax.net.ssl.SSLContext
import javax.net.ssl.SSLEngine
import javax.net.ssl.SSLEngineResult
import javax.net.ssl.X509TrustManager

internal const val MAX_CIPHER_BYTES = 18432
internal const val OPUS_PACKET_BYTES = 92
internal const val OPUS_FEEDBACK_FRAMES = 50
private const val ADAPTIVE_OPUS_ALPN = "connect-opus-adaptive/1"
private const val INTERACTIVE_OPUS_ALPN = "connect-interactive-opus/1"
internal const val ICE_DESCRIPTION = 3
internal const val UDP_READY = 4
internal const val USE_RELAY = 5
internal const val MEDIA_PING = 6
internal const val MEDIA_PONG = 7

internal enum class OpusProfile(val bindingName: String) {
    COMPATIBLE("opus/48000/mono/20/cbr32000"),
    ADAPTIVE("opus/48000/mono/20/adaptive-cbr-v1"),
    INTERACTIVE("opus/48000/mono/20/interactive-v1");

    fun acceptsPacket(bytes: Int): Boolean =
        bytes == OPUS_PACKET_BYTES || (this != COMPATIBLE && (bytes == 52 || bytes == 72)) ||
            (this == INTERACTIVE && bytes == 112)
}

internal fun keyFingerprint(cert: X509Certificate): String =
    MessageDigest.getInstance("SHA-256").digest(cert.publicKey.encoded)
        .joinToString("") { "%02x".format(it.toInt() and 255) }

internal interface PeerTrust {
    fun check(fingerprint: String)
    fun remember(fingerprint: String)
    fun verified(fingerprint: String): Boolean
}

internal class PeerKeyChanged(val fingerprint: String) : CertificateException("Peer key changed")

private val identityCurve: ECParameterSpec by lazy {
    AlgorithmParameters.getInstance("EC").apply { init(ECGenParameterSpec("secp256r1")) }
        .getParameterSpec(ECParameterSpec::class.java)
}

// This is standard mutually authenticated TLS, not a new key-exchange protocol.
// Self-signed endpoint certificates are authenticated by locally pinned public
// keys. First use is TOFU until fingerprints are compared out of band.
internal fun endpointEngine(keys: KeyManager, trust: PeerTrust, incoming: Boolean): SSLEngine {
    val manager = object : X509TrustManager {
        override fun getAcceptedIssuers(): Array<X509Certificate> = emptyArray()
        private fun check(chain: Array<out X509Certificate>?) {
            if (chain == null || chain.size != 1) throw CertificateException("Invalid endpoint")
            val cert = chain[0]
            cert.checkValidity()
            val key = cert.publicKey as? ECPublicKey ?: throw CertificateException("Invalid key")
            if (key.params.curve != identityCurve.curve || key.params.generator != identityCurve.generator ||
                key.params.order != identityCurve.order || key.params.cofactor != identityCurve.cofactor ||
                !cert.sigAlgName.equals("SHA256withECDSA", ignoreCase = true))
                throw CertificateException("Invalid key")
            cert.verify(key)
            trust.check(keyFingerprint(cert))
        }
        override fun checkClientTrusted(chain: Array<out X509Certificate>?, authType: String?) = check(chain)
        override fun checkServerTrusted(chain: Array<out X509Certificate>?, authType: String?) = check(chain)
    }
    // A fresh context per media connection prevents cross-call session resumption.
    val context = SSLContext.getInstance("TLS")
    context.init(arrayOf(keys), arrayOf(manager), null)
    return context.createSSLEngine().apply {
        useClientMode = !incoming
        enabledProtocols = supportedProtocols.filter { it == "TLSv1.3" || it == "TLSv1.2" }.toTypedArray()
        enabledCipherSuites = supportedCipherSuites.filter {
            it in setOf("TLS_AES_128_GCM_SHA256", "TLS_AES_256_GCM_SHA384",
                "TLS_CHACHA20_POLY1305_SHA256", "TLS_ECDHE_ECDSA_WITH_AES_128_GCM_SHA256",
                "TLS_ECDHE_ECDSA_WITH_AES_256_GCM_SHA384")
        }.toTypedArray()
        if (enabledProtocols.isEmpty() || enabledCipherSuites.isEmpty())
            throw CertificateException("TLS unavailable")
        if (incoming) needClientAuth = true
    }
}

internal data class CallBinding(val id: String, val local: String, val remote: String, val origin: String) {
    init {
        require(Regex("[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}").matches(id))
        require(Regex("[0-9]{10}").matches(local) && Regex("[0-9]{10}").matches(remote) && local != remote)
        val uri = java.net.URI(origin)
        require(origin.length <= 1024 && origin.all { it.code in 33..126 } &&
            uri.host != null && uri.userInfo == null && uri.query == null && uri.fragment == null && uri.path in listOf("", "/") &&
            (uri.scheme == "https" || (uri.scheme == "http" && uri.host in listOf("localhost", "127.0.0.1", "::1", "[::1]", "10.0.2.2"))))
    }
    fun hello(profile: OpusProfile, reverse: Boolean = false): ByteArray =
        "CONNECT-E2EE/2\n$origin\n$id\n${if (reverse) remote else local}\n${if (reverse) local else remote}\n${profile.bindingName}\n".toByteArray(Charsets.US_ASCII)
}

// Ordered TLS records are tunneled over the opaque WSS relay. All input/output
// buffers are bounded; no encrypted stream byte may be silently discarded.
// Callers serialize these methods; no PCM or key material enters Dart.
internal class EndpointTls(
    private val engine: SSLEngine,
    private val binding: CallBinding,
    private val trust: PeerTrust,
    private val wire: (ByteArray) -> Unit,
    private val authenticated: (String, Boolean, String?, OpusProfile) -> Unit,
    private val audio: (ByteArray) -> Boolean,
    private val comparison: (SSLEngine) -> String? = { null },
    private val supportAdaptiveOpus: Boolean = false,
    private val feedback: (Int, Int, Int) -> Unit = { _, _, _ -> },
    private val supportInteractive: Boolean = false,
    private val control: (Int, ByteArray) -> Unit = { _, _ -> },
) {
    private val network = ByteBuffer.allocate(65536)
    private val output = ByteBuffer.allocate(32768)
    private val decoded = ByteBuffer.allocate(32768)
    private val application = ByteBuffer.allocate(65536)
    private var begun = false
    private var handshake = false
    private var helloSent = false
    private var bound = false
    private var closed = false
    private var acceptedAudio = false
    private var profile = OpusProfile.COMPATIBLE

    // The Android caller enables this only on API 29+. Host tests use JDK TLS.
    @android.annotation.SuppressLint("NewApi")
    private fun offerAdaptiveOpus() {
        engine.sslParameters = engine.sslParameters.apply {
            applicationProtocols = if (supportInteractive) arrayOf(INTERACTIVE_OPUS_ALPN, ADAPTIVE_OPUS_ALPN)
                else arrayOf(ADAPTIVE_OPUS_ALPN)
        }
    }

    @android.annotation.SuppressLint("NewApi")
    private fun negotiatedProfile(): OpusProfile {
        if (!supportAdaptiveOpus) return OpusProfile.COMPATIBLE
        return when (engine.applicationProtocol.orEmpty()) {
            "" -> OpusProfile.COMPATIBLE
            ADAPTIVE_OPUS_ALPN -> OpusProfile.ADAPTIVE
            INTERACTIVE_OPUS_ALPN -> OpusProfile.INTERACTIVE.also { check(supportInteractive) }
            else -> error("Unexpected endpoint media profile")
        }
    }

    fun begin() {
        check(!closed && !begun)
        begun = true
        if (supportAdaptiveOpus) offerAdaptiveOpus()
        engine.beginHandshake()
        pump()
    }

    fun receive(bytes: ByteArray): Boolean {
        check(begun && !closed && bytes.size in 1..MAX_CIPHER_BYTES)
        check(network.remaining() >= bytes.size)
        network.put(bytes)
        acceptedAudio = false
        pump()
        return acceptedAudio
    }

    fun send(packet: ByteArray) {
        check(bound && !closed && profile.acceptsPacket(packet.size))
        writeFrame(1, packet)
    }

    fun sendFeedback(missingFrames: Int, jitter: Int = 0, rtt: Int = -1) {
        check(bound && !closed && profile != OpusProfile.COMPATIBLE && missingFrames in 0..OPUS_FEEDBACK_FRAMES)
        val bytes = if (profile == OpusProfile.INTERACTIVE) {
            check(jitter in 0..1000 && rtt in -1..4000)
            ByteBuffer.allocate(5).put(missingFrames.toByte()).putShort(jitter.toShort()).putShort(rtt.toShort()).array()
        } else byteArrayOf(missingFrames.toByte())
        writeFrame(2, bytes)
    }

    fun sendControl(kind: Int, payload: ByteArray = byteArrayOf()) {
        check(bound && !closed && profile == OpusProfile.INTERACTIVE && validControl(kind, payload.size))
        writeFrame(kind, payload)
    }

    private fun validControl(kind: Int, size: Int) = when (kind) {
        ICE_DESCRIPTION -> size in 1..4096
        UDP_READY, USE_RELAY -> size == 0
        MEDIA_PING, MEDIA_PONG -> size == 4
        else -> false
    }

    fun close() {
        closed = true
        engine.closeOutbound()
        network.array().fill(0)
        application.array().fill(0)
        decoded.array().fill(0)
        output.array().fill(0)
    }

    private fun emit() {
        output.flip()
        while (output.hasRemaining()) {
            val bytes = ByteArray(minOf(output.remaining(), MAX_CIPHER_BYTES))
            output.get(bytes)
            wire(bytes)
        }
        output.clear()
    }

    private fun writeFrame(kind: Int, payload: ByteArray) {
        val input = ByteBuffer.allocate(payload.size + 3)
        input.putShort((payload.size + 1).toShort()).put(kind.toByte()).put(payload).flip()
        while (input.hasRemaining()) {
            val result = engine.wrap(input, output)
            check(result.status == SSLEngineResult.Status.OK && result.bytesConsumed() > 0)
            emit()
        }
    }

    private fun pump() {
        repeat(256) {
            when (engine.handshakeStatus) {
                SSLEngineResult.HandshakeStatus.NEED_TASK -> {
                    while (true) (engine.delegatedTask ?: break).run()
                }
                SSLEngineResult.HandshakeStatus.NEED_WRAP -> {
                    val result = engine.wrap(ByteBuffer.allocate(0), output)
                    check(result.status == SSLEngineResult.Status.OK)
                    emit()
                }
                else -> {
                    if (engine.handshakeStatus == SSLEngineResult.HandshakeStatus.NOT_HANDSHAKING && !handshake) {
                        handshake = true
                        check(engine.session.protocol in setOf("TLSv1.2", "TLSv1.3"))
                        profile = negotiatedProfile()
                    }
                    if (handshake && !helloSent) {
                        helloSent = true
                        writeFrame(0, binding.hello(profile))
                    }
                    if (network.position() == 0) return
                    network.flip()
                    val result = engine.unwrap(network, decoded)
                    network.compact()
                    check(result.status != SSLEngineResult.Status.CLOSED &&
                        result.status != SSLEngineResult.Status.BUFFER_OVERFLOW)
                    decoded.flip()
                    check(application.remaining() >= decoded.remaining())
                    application.put(decoded)
                    decoded.clear()
                    readFrames()
                    if (result.status == SSLEngineResult.Status.BUFFER_UNDERFLOW) return
                    if (result.bytesConsumed() == 0 && result.bytesProduced() == 0 &&
                        engine.handshakeStatus == SSLEngineResult.HandshakeStatus.NOT_HANDSHAKING) return
                }
            }
        }
        error("TLS work bound exceeded")
    }

    private fun readFrames() {
        application.flip()
        while (application.remaining() >= 2) {
            application.mark()
            val size = application.short.toInt() and 65535
            check(size in 1..(if (profile == OpusProfile.INTERACTIVE) 4097 else 2048))
            if (application.remaining() < size) {
                application.reset()
                break
            }
            val kind = application.get().toInt()
            val payload = ByteArray(size - 1)
            application.get(payload)
            if (!bound) {
                check(handshake && helloSent && kind == 0 && payload.contentEquals(binding.hello(profile, reverse = true)))
                val fingerprint = keyFingerprint(engine.session.peerCertificates[0] as X509Certificate)
                val code = comparison(engine)
                check(code == null || Regex("[0-9a-f]{24}").matches(code))
                trust.remember(fingerprint) // Persistence failures must stop before microphone capture.
                bound = true
                authenticated(fingerprint, trust.verified(fingerprint), code, profile)
            } else if (kind == 1) {
                check(profile.acceptsPacket(payload.size))
                acceptedAudio = audio(payload) || acceptedAudio
            } else if (kind == 2) {
                check(profile != OpusProfile.COMPATIBLE && payload.size == (if (profile == OpusProfile.INTERACTIVE) 5 else 1))
                val fields = ByteBuffer.wrap(payload)
                val missingFrames = fields.get().toInt()
                val jitter = if (fields.hasRemaining()) fields.short.toInt() else 0
                val rtt = if (fields.hasRemaining()) fields.short.toInt() else -1
                check(missingFrames in 0..OPUS_FEEDBACK_FRAMES && jitter in 0..1000 && rtt in -1..4000)
                feedback(missingFrames, jitter, rtt)
            } else {
                check(profile == OpusProfile.INTERACTIVE && validControl(kind, payload.size))
                control(kind, payload)
            }
        }
        application.compact()
    }
}
