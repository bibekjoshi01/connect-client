package dev.connect.connect_mobile

import android.app.Application
import android.net.Uri
import android.os.ParcelFileDescriptor
import android.provider.OpenableColumns
import java.io.FileNotFoundException
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(application = Application::class, sdk = [33])
class ConnectRingtoneProviderTest {
    @Test fun stableUriServesOnlyTheBundledReadOnlyWav() {
        val provider = Robolectric.buildContentProvider(ConnectRingtoneProvider::class.java).create().get()
        val uri = ConnectRingtoneProvider.soundUri(RuntimeEnvironment.getApplication().packageName)
        assertEquals("audio/wav", provider.getType(uri))
        val header = ParcelFileDescriptor.AutoCloseInputStream(provider.openFile(uri, "r")).use { it.readNBytes(12) }
        assertEquals("RIFF", String(header.copyOfRange(0, 4)))
        assertEquals("WAVE", String(header.copyOfRange(8, 12)))
        provider.query(uri, null, null, null, null).use {
            assertTrue(it.moveToFirst())
            assertEquals("Connect", it.getString(it.getColumnIndexOrThrow(OpenableColumns.DISPLAY_NAME)))
            assertTrue(it.getLong(it.getColumnIndexOrThrow(OpenableColumns.SIZE)) > 0)
        }
        for (invalid in listOf(
            uri.buildUpon().appendPath("../private").build(),
            uri.buildUpon().appendQueryParameter("file", "secrets").build(),
            Uri.parse("content://other.package.ringtone/incoming_v1.wav"),
        )) {
            try { provider.openFile(invalid, "r"); fail("Unexpected public file access") }
            catch (_: FileNotFoundException) {}
        }
        try { provider.openFile(uri, "rw"); fail("Ringtone must be read only") }
        catch (_: FileNotFoundException) {}
    }
}
