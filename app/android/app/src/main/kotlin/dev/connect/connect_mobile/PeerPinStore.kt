package dev.connect.connect_mobile

import android.util.AtomicFile
import java.io.ByteArrayOutputStream
import java.io.File
import org.json.JSONObject

/** Public verification material, with atomic writes and fail-closed reads.
 * SharedPreferences can silently return an empty map after XML read failure;
 * that is inappropriate for remembered peer identities.
 */
internal class PeerPinStore(private val base: File, hasDeviceIdentity: () -> Boolean) {
    private val atomic = AtomicFile(base)

    init {
        synchronized(lock) {
            if (!base.exists() && !File(base.path + ".bak").exists()) {
                check(!hasDeviceIdentity()) { "Peer identity store is missing" }
                write(emptyMap())
            }
            read()
        }
    }

    fun get(key: String): String? = synchronized(lock) { read()[key] }

    fun remember(key: String, fingerprint: String) = synchronized(lock) {
        val values = read().toMutableMap()
        val old = values[key]
        if (old != null && old.substringBefore(':') != fingerprint) throw PeerKeyChanged(fingerprint)
        if (old == null) {
            check(values.size < 1000) { "Peer identity store is full" }
            values[key] = "$fingerprint:u"
            write(values)
        }
    }

    fun verify(key: String, fingerprint: String, replace: Boolean) = synchronized(lock) {
        val values = read().toMutableMap()
        val old = values[key] ?: error("No peer identity")
        require(replace || old.substringBefore(':') == fingerprint)
        values[key] = "$fingerprint:v"
        write(values)
    }

    private fun read(): Map<String, String> {
        val bytes = ByteArrayOutputStream()
        atomic.openRead().use { input ->
            val buffer = ByteArray(2048)
            while (true) {
                val count = input.read(buffer)
                if (count == -1) break
                check(bytes.size() + count <= 256 * 1024) { "Peer identity store is too large" }
                bytes.write(buffer, 0, count)
            }
        }
        val root = JSONObject(bytes.toString("UTF-8"))
        check(root.length() == 2 && root.getInt("version") == 2)
        val entries = root.getJSONObject("pins")
        check(entries.length() <= 1000)
        val result = mutableMapOf<String, String>()
        for (key in entries.keys()) {
            val value = entries.getString(key)
            check(Regex("p\\.[0-9a-f]{64}").matches(key) && Regex("[0-9a-f]{64}:[uv]").matches(value))
            result[key] = value
        }
        return result
    }

    private fun write(values: Map<String, String>) {
        check(values.size <= 1000 && values.all { (key, value) ->
            Regex("p\\.[0-9a-f]{64}").matches(key) && Regex("[0-9a-f]{64}:[uv]").matches(value)
        })
        val data = JSONObject().put("version", 2).put("pins", JSONObject(values)).toString().toByteArray(Charsets.UTF_8)
        check(data.size <= 256 * 1024)
        val output = atomic.startWrite()
        try {
            output.write(data)
            output.fd.sync()
            atomic.finishWrite(output)
        } catch (error: Exception) {
            atomic.failWrite(output)
            throw error
        }
        check(read() == values) { "Peer identity was not persisted" }
    }

    companion object {
        const val NAME = "connect-peer-keys-v2.json"
        private val lock = Any()
    }
}
