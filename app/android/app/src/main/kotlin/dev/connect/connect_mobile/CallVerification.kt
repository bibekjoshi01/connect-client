package dev.connect.connect_mobile

import android.net.ssl.SSLEngines
import android.os.Build
import androidx.annotation.RequiresApi
import javax.net.ssl.SSLEngine

/** RFC 9266 tls-exporter channel binding, displayed as 96 bits of comparison data.
 * This is not a media key and never replaces TLS or peer-key pinning.
 * TLS 1.2 is excluded because its EMS prerequisite is not exposed by Android.
 */
internal fun callComparison(engine: SSLEngine): String? {
    if (Build.VERSION.SDK_INT < 31 || engine.session.protocol != "TLSv1.3") return null
    return PlatformExporter.comparison(engine)
}

@RequiresApi(31)
private object PlatformExporter {
    fun comparison(engine: SSLEngine): String {
        check(SSLEngines.isSupportedEngine(engine))
        val binding = SSLEngines.exportKeyingMaterial(
            engine, "EXPORTER-Channel-Binding", byteArrayOf(), 32,
        ) ?: error("TLS channel binding unavailable")
        try {
            check(binding.size == 32)
            return binding.take(12).joinToString("") { "%02x".format(it.toInt() and 255) }
        } finally { binding.fill(0) }
    }
}
