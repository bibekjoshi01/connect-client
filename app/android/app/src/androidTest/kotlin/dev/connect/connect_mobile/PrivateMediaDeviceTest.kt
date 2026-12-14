package dev.connect.connect_mobile

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.KeyStore
import java.util.ArrayDeque
import java.util.UUID
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.CountDownLatch
import java.util.concurrent.FutureTask
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference
import kotlin.math.abs
import kotlin.math.sin
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

// No accounts, microphone, network or normal-app data. Run only in Connect QA.
@RunWith(AndroidJUnit4::class)
class PrivateMediaDeviceTest {
    @Test fun packagedSpeechModelAndDecodedAudioTapWorkOnAndroid() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        check(context.packageName.endsWith(".qa"))
        val sender = NativeVoice.create(1, 0, 0, OpusProfile.INTERACTIVE)
        val receiver = NativeVoice.create(2, 0, 0, OpusProfile.INTERACTIVE)
        assertTrue(sender != 0L && receiver != 0L)
        try {
            val generation = NativeVoice.setSpeechAnalysis(receiver, true)
            val input = ShortArray(960) { (7000 * sin(it * .06)).toInt().toShort() }
            val frame = ShortArray(960)
            val info = LongArray(2)
            openSpeechSpoofModel(context.assets).use { model ->
                val window = SpeechAnalysisWindow(model.windowSamples)
                repeat(model.windowSamples / 320 + 10) {
                    val packet = requireNotNull(NativeVoice.capture(sender, input, false))
                    assertTrue(NativeVoice.receive(receiver, packet))
                    assertNotNull(NativeVoice.playout(receiver))
                    assertTrue(NativeVoice.readSpeechFrame(receiver, generation, frame, info))
                    window.append(frame, info[1] == NativeVoice.SPEECH_FRAME_DECODED)
                }
                assertTrue(window.eligible)
                val samples = FloatArray(model.windowSamples)
                repeat(2) {
                    window.copyTo(samples)
                    assertTrue(model.spoofScore(samples) in 0f..1f)
                }
            }
            NativeVoice.setSpeechAnalysis(receiver, false)
            assertNotNull(NativeVoice.playout(receiver))
            assertFalse(NativeVoice.readSpeechFrame(receiver, generation, frame, info))
        } finally {
            NativeVoice.close(sender)
            NativeVoice.close(receiver)
        }
    }

    @Test fun quietSpeechReplayWarnsOnSyntheticSpeech() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        check(context.packageName.endsWith(".qa"))
        assumeTrue(InstrumentationRegistry.getArguments().getString("connectSpeechReplay") == "true")

        fun replay(fixture: String): Boolean {
            val file = context.filesDir.resolve(fixture)
            check(file.length() in 1920L..1_920_000L)
            val pcm = ByteBuffer.wrap(file.readBytes()).order(ByteOrder.LITTLE_ENDIAN).asShortBuffer()
            val sender = NativeVoice.create(1, 0, 0, OpusProfile.INTERACTIVE)
            val receiver = NativeVoice.create(2, 0, 0, OpusProfile.INTERACTIVE)
            check(sender != 0L && receiver != 0L)
            val worker = ThreadPoolExecutor(1, 1, 0, TimeUnit.SECONDS, ArrayBlockingQueue(1))
            val ready = CountDownLatch(1)
            val completed = CountDownLatch(1)
            val latest = AtomicReference<SpeechDetectionUpdate>()
            val detector = CallSpeechDetection(receiver, worker, {
                openSpeechSpoofModel(context.assets).also { ready.countDown() }
            }) { update ->
                if (update.score != null || update.unavailable) {
                    latest.set(update)
                    completed.countDown()
                }
            }
            try {
                detector.start()
                assertTrue("Model loaded", ready.await(8, TimeUnit.SECONDS))
                val frame = ShortArray(960)
                while (pcm.remaining() >= frame.size) {
                    pcm.get(frame)
                    val packet = requireNotNull(NativeVoice.capture(sender, frame, false))
                    assertTrue(NativeVoice.receive(receiver, packet))
                    assertNotNull(NativeVoice.playout(receiver))
                    Thread.sleep(20)
                }
                completed.await(2, TimeUnit.SECONDS)
                assertFalse("Model is available throughout the replay", latest.get()?.unavailable == true)
                return latest.get()?.score != null
            } finally {
                detector.close()
                worker.shutdownNow()
                worker.awaitTermination(5, TimeUnit.SECONDS)
                NativeVoice.close(sender)
                NativeVoice.close(receiver)
            }
        }

        assertFalse("Genuine speech raised a warning", replay("speech-genuine.pcm"))
        assertTrue("Quiet synthetic speech should raise a warning", replay("speech-quiet-spoof.pcm"))
    }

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
        val replacementAccount = UUID.randomUUID().toString()
        val identityA = MediaIdentity(origin, accountA)
        val identityB = MediaIdentity(origin, accountB)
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
        val a = EndpointTls(endpointEngine(identityA.keys, false),
            CallBinding(call, "0123456789", "9876543210", origin),
            { aWire.add(it) }, { code, profile ->
                assertEquals(expectedProfile, profile)
                sender = NativeVoice.create(1, 65534, 0xfffff000, profile)
                assertTrue(sender != 0L)
                aReady = true
                aCode = code
            },
            { NativeVoice.receive(sender, it) }, ::callComparison,
            supportAdaptiveOpus = supportAdaptiveOpus,
            feedback = { missing, jitter, rtt -> check(NativeVoice.applyFeedback(sender, missing, jitter, rtt)) })
        val b = EndpointTls(endpointEngine(identityB.keys, true),
            CallBinding(call, "9876543210", "0123456789", origin),
            { bWire.add(it) }, { code, profile ->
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
                assertEquals(8, aCode!!.length)
                assertEquals(aCode, bCode)
                // Pair a compatible endpoint with an adaptive offer in both
                // directions, including after a replacement of the callee key.
                val replacement = MediaIdentity(origin, replacementAccount)
                for (adaptiveCaller in listOf(false, true)) {
                    val nextA = ArrayDeque<ByteArray>()
                    val nextB = ArrayDeque<ByteArray>()
                    var nextACode: String? = null
                    var nextBCode: String? = null
                    val aa = EndpointTls(endpointEngine(identityA.keys, false),
                        CallBinding(call, "0123456789", "9876543210", origin),
                        { nextA.add(it) }, { code, profile ->
                            assertEquals(OpusProfile.COMPATIBLE, profile)
                            nextACode = code
                        }, { true }, ::callComparison, supportAdaptiveOpus = adaptiveCaller)
                    val newPeer = if (adaptiveCaller) replacement else identityB
                    val bb = EndpointTls(endpointEngine(newPeer.keys, true),
                        CallBinding(call, "9876543210", "0123456789", origin),
                        { nextB.add(it) }, { code, profile ->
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
        } finally {
            a.close(); b.close()
            NativeVoice.close(sender); NativeVoice.close(receiver)
            val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
            for (account in listOf(accountA, accountB, replacementAccount)) {
                store.deleteEntry("connect-e2ee-${scopeHash("$origin\n$account")}")
            }
        }
    }
}
