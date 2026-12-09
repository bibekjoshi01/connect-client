package dev.connect.connect_mobile

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.security.KeyStore
import java.io.File
import java.util.ArrayDeque
import java.util.UUID
import kotlin.math.abs
import kotlin.math.sin
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith

// No accounts, microphone, network or normal-app data. Run only in Connect QA.
@RunWith(AndroidJUnit4::class)
class PrivateMediaDeviceTest {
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
        var aCode: String? = null
        var bCode: String? = null
        val sender = NativeVoice.create(1, 65534, 0xfffff000)
        val receiver = NativeVoice.create(2, 0, 0)
        assertTrue(sender != 0L && receiver != 0L)
        val a = EndpointTls(endpointEngine(identityA.keys, identityA, false),
            CallBinding(call, "0123456789", "9876543210", origin), identityA,
            { aWire.add(it) }, { peer, _, code -> assertEquals(identityB.fingerprint, peer); aReady = true; aCode = code },
            { NativeVoice.receive(sender, it) }, ::callComparison)
        val b = EndpointTls(endpointEngine(identityB.keys, identityB, true),
            CallBinding(call, "9876543210", "0123456789", origin), identityB,
            { bWire.add(it) }, { peer, _, code -> assertEquals(identityA.fingerprint, peer); bReady = true; bCode = code },
            { NativeVoice.receive(receiver, it) }, ::callComparison)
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
            // Same identities and call binding, fresh TLS connection: a fresh
            // exporter must produce a different shared comparison sequence.
            val nextA = ArrayDeque<ByteArray>()
            val nextB = ArrayDeque<ByteArray>()
            var nextACode: String? = null
            var nextBCode: String? = null
            val aa = EndpointTls(endpointEngine(identityA.keys, identityA, false),
                CallBinding(call, "0123456789", "9876543210", origin), identityA,
                { nextA.add(it) }, { _, _, code -> nextACode = code }, { true }, ::callComparison)
            val bb = EndpointTls(endpointEngine(identityB.keys, identityB, true),
                CallBinding(call, "9876543210", "0123456789", origin), identityB,
                { nextB.add(it) }, { _, _, code -> nextBCode = code }, { true }, ::callComparison)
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
