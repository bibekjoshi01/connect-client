package dev.connect.connect_mobile

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.security.KeyStore
import java.io.File
import java.util.ArrayDeque
import java.util.UUID
import java.util.concurrent.FutureTask
import java.util.concurrent.TimeUnit
import kotlin.math.abs
import kotlin.math.sin
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith

// No accounts, microphone, network or normal-app data. Run only in Connect QA.
@RunWith(AndroidJUnit4::class)
class PrivateMediaDeviceTest {
    @Test fun nativeIceUsesAuthenticatedSrtpOnAndroid() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        check(context.packageName.endsWith(".qa"))
        val a = NativeUdp.create(true, 11, byteArrayOf())
        val b = NativeUdp.create(false, 12, byteArrayOf())
        assertTrue(a != 0L && b != 0L)
        try {
            val offer = requireNotNull(NativeUdp.description(a))
            val answer = requireNotNull(NativeUdp.description(b))
            val outgoing = FutureTask { NativeUdp.connect(a, answer) }
            Thread(outgoing).start()
            assertTrue(NativeUdp.connect(b, offer))
            assertTrue(outgoing.get(7, TimeUnit.SECONDS))
            val handle = NativeVoice.create(11, 100, 48000, OpusProfile.INTERACTIVE)
            assertTrue(handle != 0L)
            val packet = try {
                requireNotNull(NativeVoice.capture(handle, ShortArray(960), false))
            } finally {
                NativeVoice.close(handle)
            }
            val receiving = FutureTask { NativeUdp.read(b) }
            Thread(receiving).start()
            assertTrue(NativeUdp.write(a, packet))
            assertArrayEquals(packet, receiving.get(3, TimeUnit.SECONDS))
        } finally {
            NativeUdp.close(a)
            NativeUdp.close(b)
        }
    }

    @Test fun androidKeystoreMutualTlsProtectsRealNativeOpus() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        check(context.packageName.endsWith(".qa")) { "Use -PconnectQa=true" }
        val origin = "https://privacy-device-test.invalid"
        val accountA = UUID.randomUUID().toString()
        val accountB = UUID.randomUUID().toString()
        val pinsFile = File(context.noBackupFilesDir, "qa-pins-$accountA.json")
        val pins = PeerPinStore(pinsFile) { false }
        val identityA = MediaIdentity(context, origin, accountA, "9876543210", pins)
        val identityB = MediaIdentity(context, origin, accountB, "0123456789", pins)
        val call = UUID.randomUUID().toString()
        val aWire = ArrayDeque<ByteArray>()
        val bWire = ArrayDeque<ByteArray>()
        var aReady = false
        var bReady = false
        var receiverAcceptedAudio = false
        var aCode: String? = null
        var bCode: String? = null
        val supportAdaptiveOpus = android.os.Build.VERSION.SDK_INT >= 29
        val expectedProfile = if (supportAdaptiveOpus) OpusProfile.ADAPTIVE else OpusProfile.COMPATIBLE
        var sender = 0L
        var receiver = 0L
        val a = EndpointTls(endpointEngine(identityA.keys, identityA, false),
            CallBinding(call, "0123456789", "9876543210", origin), identityA,
            { aWire.add(it) }, { peer, _, code, profile ->
                assertEquals(identityB.fingerprint, peer)
                assertEquals(expectedProfile, profile)
                sender = NativeVoice.create(1, 65534, 0xfffff000, profile)
                assertTrue(sender != 0L)
                aReady = true
                aCode = code
            },
            { NativeVoice.receive(sender, it) }, ::callComparison,
            supportAdaptiveOpus = supportAdaptiveOpus,
            feedback = { missing, jitter, rtt -> check(NativeVoice.applyFeedback(sender, missing, jitter, rtt)) })
        val b = EndpointTls(endpointEngine(identityB.keys, identityB, true),
            CallBinding(call, "9876543210", "0123456789", origin), identityB,
            { bWire.add(it) }, { peer, _, code, profile ->
                assertEquals(identityA.fingerprint, peer)
                assertEquals(expectedProfile, profile)
                receiver = NativeVoice.create(2, 0, 0, profile)
                assertTrue(receiver != 0L)
                bReady = true
                bCode = code
            },
            { NativeVoice.receive(receiver, it).also { accepted -> receiverAcceptedAudio = accepted } }, ::callComparison,
            supportAdaptiveOpus = supportAdaptiveOpus)
        fun drain() {
            repeat(100) {
                if (aWire.isEmpty() && bWire.isEmpty()) return
                while (aWire.isNotEmpty()) b.receive(aWire.removeFirst())
                while (bWire.isNotEmpty()) a.receive(bWire.removeFirst())
            }
            error("Device TLS did not converge")
        }
        try {
            b.begin(); a.begin(); drain()
            assertTrue(aReady && bReady)
            if (android.os.Build.VERSION.SDK_INT >= 31) {
                assertNotNull(aCode)
                assertEquals(24, aCode!!.length)
                assertEquals(aCode, bCode)
                // Pair a compatible endpoint with an adaptive offer in both
                // directions. Each fresh connection also has a fresh exporter.
                for (adaptiveCaller in listOf(false, true)) {
                    val nextA = ArrayDeque<ByteArray>()
                    val nextB = ArrayDeque<ByteArray>()
                    var nextACode: String? = null
                    var nextBCode: String? = null
                    val aa = EndpointTls(endpointEngine(identityA.keys, identityA, false),
                        CallBinding(call, "0123456789", "9876543210", origin), identityA,
                        { nextA.add(it) }, { _, _, code, profile ->
                            assertEquals(OpusProfile.COMPATIBLE, profile)
                            nextACode = code
                        }, { true }, ::callComparison, supportAdaptiveOpus = adaptiveCaller)
                    val bb = EndpointTls(endpointEngine(identityB.keys, identityB, true),
                        CallBinding(call, "9876543210", "0123456789", origin), identityB,
                        { nextB.add(it) }, { _, _, code, profile ->
                            assertEquals(OpusProfile.COMPATIBLE, profile)
                            nextBCode = code
                        }, { true }, ::callComparison, supportAdaptiveOpus = !adaptiveCaller)
                    try {
                        bb.begin(); aa.begin()
                        repeat(100) {
                            while (nextA.isNotEmpty()) bb.receive(nextA.removeFirst())
                            while (nextB.isNotEmpty()) aa.receive(nextB.removeFirst())
                        }
                        assertNotNull(nextACode)
                        assertEquals(nextACode, nextBCode)
                        assertNotEquals(aCode, nextACode)
                    } finally { aa.close(); bb.close() }
                }
            } else {
                assertNull(aCode)
                assertNull(bCode)
            }
            var energy = 0L
            var reverseEnergy = 0L
            repeat(12) { frame ->
                val pcm = ShortArray(960) { i -> (8000 * sin(2 * Math.PI * 1000 * (frame * 960 + i) / 48000)).toInt().toShort() }
                val packet = NativeVoice.capture(sender, pcm, false)!!
                assertEquals(92, packet.size)
                a.send(packet)
                assertFalse(aWire.any { it.contentEquals(packet) })
                drain()
                val played = NativeVoice.playout(receiver)!!
                assertEquals(960, played.size)
                for (sample in played) energy += abs(sample.toInt())
                b.send(NativeVoice.capture(receiver, pcm, false)!!)
                drain()
                for (sample in NativeVoice.playout(sender)!!) reverseEnergy += abs(sample.toInt())
            }
            assertTrue(energy > 1000000)
            assertTrue(reverseEnergy > 1000000)
            if (supportAdaptiveOpus) {
                // Let the receiver run ahead of arrivals. Feedback measures
                // missed deadlines without dropping any encrypted bytes.
                repeat(OPUS_FEEDBACK_FRAMES + 2) { NativeVoice.playout(receiver) }
                val missing = NativeVoice.takeFeedback(receiver)
                assertTrue(missing in 8..OPUS_FEEDBACK_FRAMES)
                b.sendFeedback(missing)
                drain()
                val packet = NativeVoice.capture(sender, ShortArray(960), true)!!
                assertEquals(52, packet.size)
                receiverAcceptedAudio = false
                a.send(packet)
                drain()
                assertTrue(receiverAcceptedAudio)
            }
            assertFalse(identityA.verified(identityB.fingerprint))
            identityA.verify(identityB.fingerprint, false)
            assertTrue(identityA.verified(identityB.fingerprint))
            assertThrows(PeerKeyChanged::class.java) { identityA.check("0".repeat(64)) }
        } finally {
            a.close(); b.close()
            NativeVoice.close(sender); NativeVoice.close(receiver)
            val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
            for (account in listOf(accountA, accountB)) {
                store.deleteEntry("connect-e2ee-${scopeHash("$origin\n$account")}")
            }
            pinsFile.delete()
            File(pinsFile.path + ".bak").delete()
            File(pinsFile.path + ".new").delete()
        }
    }
}
