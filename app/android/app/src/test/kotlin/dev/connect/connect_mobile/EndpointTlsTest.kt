package dev.connect.connect_mobile

import java.io.File
import java.nio.file.Files
import java.security.KeyStore
import java.security.cert.X509Certificate
import java.util.ArrayDeque
import javax.net.ssl.KeyManager
import javax.net.ssl.KeyManagerFactory
import org.junit.Assert.*
import org.junit.Test

class EndpointTlsTest {
    companion object {
        // Generate short-lived synthetic credentials with the JDK's standard
        // keytool. No private-key fixture or production credential is committed.
        private fun identity(): Pair<KeyManager, String> {
            val folder = Files.createTempDirectory("connect-tls-test").toFile()
            try {
                val file = File(folder, "test.p12")
                val process = ProcessBuilder(File(System.getProperty("java.home"), "bin/keytool").path,
                    "-genkeypair", "-alias", "test", "-keyalg", "EC", "-groupname", "secp256r1",
                    "-sigalg", "SHA256withECDSA", "-dname", "CN=Connect Test", "-validity", "1",
                    "-storetype", "PKCS12", "-keystore", file.path, "-storepass", "fixture-only",
                    "-keypass", "fixture-only", "-noprompt").redirectErrorStream(true).start()
                process.inputStream.readBytes()
                check(process.waitFor() == 0)
                val store = KeyStore.getInstance("PKCS12")
                file.inputStream().use { store.load(it, "fixture-only".toCharArray()) }
                val keys = KeyManagerFactory.getInstance(KeyManagerFactory.getDefaultAlgorithm())
                keys.init(store, "fixture-only".toCharArray())
                return keys.keyManagers[0] to keyFingerprint(store.getCertificate("test") as X509Certificate)
            } finally { folder.deleteRecursively() }
        }
        private val first by lazy { identity() }
        private val second by lazy { identity() }
    }
    private class Pins(var expected: String? = null) : PeerTrust {
        override fun check(fingerprint: String) {
            if (expected != null && expected != fingerprint) throw PeerKeyChanged(fingerprint)
        }
        override fun remember(fingerprint: String) { check(fingerprint); expected = fingerprint }
        override fun verified(fingerprint: String) = false
    }
    private class Link(
        reverseId: String = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa",
        pin: Pins = Pins(),
        protocol: String? = null,
        remoteOrigin: String = "https://connect.test",
        adaptiveA: Boolean = false,
        adaptiveB: Boolean = false,
        interactive: Boolean = false,
    ) {
        val aWire = ArrayDeque<ByteArray>()
        val bWire = ArrayDeque<ByteArray>()
        val received = mutableListOf<ByteArray>()
        val reports = mutableListOf<Int>()
        val delayReports = mutableListOf<Pair<Int, Int>>()
        val controls = mutableListOf<Int>()
        var aProfile: OpusProfile? = null
        var bProfile: OpusProfile? = null
        val captured = mutableListOf<ByteArray>()
        var aReady = false
        var bReady = false
        private val bPin = Pins()
        val a = EndpointTls(endpointEngine(first.first, pin, false).apply { if (protocol != null) enabledProtocols = arrayOf(protocol) },
            CallBinding("aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa", "0123456789", "9876543210", "https://connect.test"), pin,
            { aWire.add(it); captured.add(it.clone()) }, { fp, verified, code, profile ->
                aProfile = profile
                assertNull(code) // Host JDK has no Android platform exporter.
                assertEquals(second.second, fp); assertFalse(verified); aReady = true
            }, { true }, supportAdaptiveOpus = adaptiveA || interactive,
            feedback = { missing, jitter, rtt -> reports.add(missing); delayReports.add(jitter to rtt) },
            supportInteractive = interactive)
        val b = EndpointTls(endpointEngine(second.first, bPin, true).apply { if (protocol != null) enabledProtocols = arrayOf(protocol) },
            CallBinding(reverseId, "9876543210", "0123456789", remoteOrigin), bPin,
            { bWire.add(it); captured.add(it.clone()) }, { fp, _, _, profile ->
                bProfile = profile
                assertEquals(first.second, fp); bReady = true
            }, { received.add(it); true }, supportAdaptiveOpus = adaptiveB || interactive,
            supportInteractive = interactive, control = { type, _ -> controls.add(type) })
        fun start() { b.begin(); a.begin(); drain() }
        fun drain() {
            repeat(100) {
                if (aWire.isEmpty() && bWire.isEmpty()) return
                while (aWire.isNotEmpty()) deliver(b, aWire.removeFirst())
                while (bWire.isNotEmpty()) deliver(a, bWire.removeFirst())
            }
            error("handshake did not converge")
        }
        private fun deliver(peer: EndpointTls, raw: ByteArray) {
            // Deliberately split TLS records across arbitrary relay boundaries.
            var offset = 0
            while (offset < raw.size) {
                val end = minOf(offset + 37, raw.size)
                peer.receive(raw.copyOfRange(offset, end))
                offset = end
            }
        }
    }
    @Test fun mutualTlsBindsPeersAndHidesAudioFromRelay() {
        val link = Link()
        link.start()
        assertTrue(link.aReady && link.bReady)
        val audio = ByteArray(OPUS_PACKET_BYTES) { (it * 17 + 23).toByte() }
        link.a.send(audio)
        link.drain()
        assertArrayEquals(audio, link.received.single())
        assertFalse(link.captured.any { bytes -> bytes.toList().windowed(audio.size).any { it == audio.toList() } })
        link.a.close(); link.b.close()
    }
    @Test fun adaptiveProfileUsesAuthenticatedFeedbackAndAllThreePacketSizes() {
        val link = Link(adaptiveA = true, adaptiveB = true)
        link.start()
        assertEquals(OpusProfile.ADAPTIVE, link.aProfile)
        assertEquals(OpusProfile.ADAPTIVE, link.bProfile)
        for (size in listOf(52, 72, 92)) link.a.send(ByteArray(size))
        link.b.sendFeedback(8)
        link.drain()
        assertEquals(listOf(52, 72, 92), link.received.map { it.size })
        assertEquals(listOf(8), link.reports)
        assertThrows(Exception::class.java) { link.b.sendFeedback(51) }
        assertThrows(Exception::class.java) { link.a.send(ByteArray(80)) }
        link.a.close(); link.b.close()
    }

    @Test fun interactiveProfileProtectsIceControlAndKeepsRelayAudioAvailable() {
        val link = Link(interactive = true)
        assertThrows(Exception::class.java) { link.a.sendControl(UDP_READY) }
        link.start()
        assertEquals(OpusProfile.INTERACTIVE, link.aProfile)
        assertEquals(OpusProfile.INTERACTIVE, link.bProfile)
        link.a.sendControl(ICE_DESCRIPTION, "fixture-ice-description".toByteArray())
        link.a.sendControl(UDP_READY)
        link.a.sendControl(USE_RELAY)
        link.b.sendFeedback(3, 27, 180)
        link.a.send(ByteArray(112))
        link.drain()
        assertEquals(listOf(ICE_DESCRIPTION, UDP_READY, USE_RELAY), link.controls)
        assertEquals(listOf(3), link.reports)
        assertEquals(listOf(27 to 180), link.delayReports)
        assertEquals(112, link.received.single().size)
        link.a.close(); link.b.close()
    }

    @Test fun eitherLegacyEndpointKeepsTheOriginalAuthenticatedProfile() {
        for (adaptiveCaller in listOf(false, true)) {
            val link = Link(adaptiveA = adaptiveCaller, adaptiveB = !adaptiveCaller)
            link.start()
            assertEquals(OpusProfile.COMPATIBLE, link.aProfile)
            assertEquals(OpusProfile.COMPATIBLE, link.bProfile)
            assertThrows(Exception::class.java) { link.b.sendFeedback(0) }
            assertThrows(Exception::class.java) { link.a.send(ByteArray(52)) }
            link.a.send(ByteArray(OPUS_PACKET_BYTES))
            link.drain()
            assertEquals(1, link.received.size)
            link.a.close(); link.b.close()
        }
    }

    @Test fun rememberedPeerKeyCannotBeSilentlyReplaced() {
        val link = Link(pin = Pins("0".repeat(64)))
        assertThrows(Exception::class.java) { link.start() }
        assertFalse(link.aReady)
        assertTrue(link.received.isEmpty())
    }
    @Test fun tls12UsesTheSameMutualAuthenticationAndProtectedAudio() {
        val link = Link(protocol = "TLSv1.2")
        link.start()
        assertTrue(link.aReady && link.bReady)
        link.a.send(ByteArray(OPUS_PACKET_BYTES) { 17 }); link.drain()
        assertEquals(1, link.received.size)
        link.a.close(); link.b.close()
    }
    @Test fun aDifferentServiceOriginCannotReuseTheCallContext() {
        val link = Link(remoteOrigin = "https://other.test")
        assertThrows(Exception::class.java) { link.start() }
        assertFalse(link.aReady || link.bReady)
    }
    @Test fun wrongCallBindingNeverEnablesAudio() {
        val link = Link(reverseId = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb")
        assertThrows(Exception::class.java) { link.start() }
        assertFalse(link.aReady || link.bReady)
        assertTrue(link.received.isEmpty())
    }
    @Test fun ciphertextTamperingAndReplayAreRejected() {
        for (tamper in listOf(true, false)) {
            val link = Link(); link.start()
            link.a.send(ByteArray(OPUS_PACKET_BYTES) { 21 })
            val record = link.aWire.removeFirst()
            if (tamper) record[record.lastIndex] = (record.last().toInt() xor 1).toByte()
            else link.b.receive(record)
            assertThrows(Exception::class.java) { link.b.receive(record) }
            assertEquals(if (tamper) 0 else 1, link.received.size)
            link.a.close(); link.b.close()
        }
    }
    @Test fun oversizedInputAndAudioBeforeHandshakeFailClosed() {
        val link = Link()
        assertThrows(Exception::class.java) { link.a.send(ByteArray(OPUS_PACKET_BYTES)) }
        assertThrows(Exception::class.java) { link.a.receive(ByteArray(MAX_CIPHER_BYTES + 1)) }
        assertFalse(link.aReady)
    }
}
