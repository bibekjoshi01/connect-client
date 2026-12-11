package dev.connect.connect_mobile

import android.net.ssl.SSLEngines
import android.os.Build
import androidx.annotation.RequiresApi
import javax.net.ssl.SSLEngine
import javax.net.ssl.SSLException

/** Four display bytes from the RFC 9266 tls-exporter channel binding.
 * The exporter is separate from the media keys.
 * TLS 1.2 is excluded because its EMS prerequisite is not exposed by Android.
 */
internal fun callComparison(engine: SSLEngine): String? {
    if (Build.VERSION.SDK_INT < 31 || engine.session.protocol != "TLSv1.3") return null
    return try {
        PlatformExporter.comparison(engine)
    } catch (_: SSLException) {
        null
    }
}

@RequiresApi(31)
private object PlatformExporter {
    fun comparison(engine: SSLEngine): String? {
        if (!SSLEngines.isSupportedEngine(engine)) return null
        val binding = SSLEngines.exportKeyingMaterial(
            engine, "EXPORTER-Channel-Binding", byteArrayOf(), 32,
        ) ?: return null
        try {
            if (binding.size != 32) return null
            return binding.take(4).joinToString("") { "%02x".format(it.toInt() and 255) }
        } finally { binding.fill(0) }
    }
}
