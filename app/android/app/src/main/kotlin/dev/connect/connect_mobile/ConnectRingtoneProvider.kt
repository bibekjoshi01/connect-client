package dev.connect.connect_mobile

import android.content.ContentProvider
import android.content.ContentValues
import android.database.Cursor
import android.database.MatrixCursor
import android.net.Uri
import android.os.ParcelFileDescriptor
import android.provider.OpenableColumns
import android.util.AtomicFile
import java.io.File
import java.io.FileNotFoundException

/** A stable, public, read-only URI for one bundled ringtone; no user files are exposed. */
class ConnectRingtoneProvider : ContentProvider() {
    override fun onCreate() = true

    private fun validate(uri: Uri) {
        if (uri != soundUri(requireNotNull(context).packageName)) throw FileNotFoundException()
    }

    @Synchronized
    private fun ringtone(): File {
        val app = requireNotNull(context)
        val directory = File(app.filesDir, "bundled_sounds").apply { mkdirs() }
        val file = File(directory, "incoming_v1.wav")
        if (!file.isFile) {
            val atomic = AtomicFile(file)
            val output = atomic.startWrite()
            try {
                app.resources.openRawResource(R.raw.connect_incoming_v1).use { it.copyTo(output) }
                atomic.finishWrite(output)
            } catch (error: Exception) {
                atomic.failWrite(output)
                throw FileNotFoundException("Bundled ringtone unavailable")
            }
        }
        return file
    }

    override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor {
        validate(uri)
        if (mode != "r") throw FileNotFoundException("Read only")
        return ParcelFileDescriptor.open(ringtone(), ParcelFileDescriptor.MODE_READ_ONLY)
    }

    override fun getType(uri: Uri): String { validate(uri); return "audio/wav" }

    override fun query(uri: Uri, projection: Array<out String>?, selection: String?,
        selectionArgs: Array<out String>?, sortOrder: String?): Cursor {
        validate(uri)
        val columns = projection ?: arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE)
        return MatrixCursor(columns).apply {
            addRow(columns.map {
                when (it) {
                    OpenableColumns.DISPLAY_NAME -> "Connect"
                    OpenableColumns.SIZE -> ringtone().length()
                    else -> null
                }
            })
        }
    }

    override fun insert(uri: Uri, values: ContentValues?): Uri? = throw UnsupportedOperationException()
    override fun update(uri: Uri, values: ContentValues?, selection: String?, selectionArgs: Array<out String>?): Int = throw UnsupportedOperationException()
    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?): Int = throw UnsupportedOperationException()

    companion object {
        fun soundUri(packageName: String): Uri = Uri.parse("content://$packageName.ringtone/incoming_v1.wav")
    }
}
