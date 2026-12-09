package dev.connect.connect_mobile

import android.util.AtomicFile
import java.io.File
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(manifest = Config.NONE, sdk = [33])
class PeerPinStoreTest {
    @get:Rule val folder = TemporaryFolder()
    private val key = "p." + "a".repeat(64)
    private val first = "b".repeat(64)
    private val replacement = "c".repeat(64)
    @Test fun pinsPersistAndReplacementRequiresExplicitVerification() {
        val file = File(folder.root, "pins.json")
        val store = PeerPinStore(file) { false }
        store.remember(key, first)
        assertEquals("$first:u", PeerPinStore(file) { true }.get(key))
        assertThrows(PeerKeyChanged::class.java) { store.remember(key, replacement) }
        assertThrows(IllegalArgumentException::class.java) { store.verify(key, replacement, false) }
        assertEquals("$first:u", store.get(key))
        store.verify(key, replacement, true)
        assertEquals("$replacement:v", PeerPinStore(file) { true }.get(key))
    }
    @Test fun corruptOrMissingStateDoesNotSilentlyBecomeFirstUse() {
        val file = File(folder.root, "pins.json")
        PeerPinStore(file) { false }.remember(key, first)
        file.writeText("incomplete JSON")
        assertThrows(Exception::class.java) { PeerPinStore(file) { true } }
        assertEquals("incomplete JSON", file.readText())
        file.delete()
        assertThrows(IllegalStateException::class.java) { PeerPinStore(file) { true } }
        assertFalse(file.exists())
    }
    @Test fun interruptedAtomicWritePreservesTheLastKnownPin() {
        val file = File(folder.root, "pins.json")
        PeerPinStore(file) { false }.remember(key, first)
        AtomicFile(file).startWrite().use { it.write("partial".toByteArray()) }
        assertEquals("$first:u", PeerPinStore(file) { true }.get(key))
    }
    @Test fun invalidInputCannotOverwriteReadablePins() {
        val file = File(folder.root, "pins.json")
        val store = PeerPinStore(file) { false }
        store.remember(key, first)
        assertThrows(IllegalStateException::class.java) { store.remember("invalid key", replacement) }
        assertEquals("$first:u", PeerPinStore(file) { true }.get(key))
    }
}
