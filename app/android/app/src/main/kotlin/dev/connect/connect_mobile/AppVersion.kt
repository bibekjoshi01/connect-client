package dev.connect.connect_mobile

import android.content.Context
import android.content.pm.PackageManager
import androidx.core.content.pm.PackageInfoCompat
import io.flutter.plugin.common.MethodChannel

internal class AppVersion(private val context: Context) {
    @Suppress("DEPRECATION")
    fun read(): Map<String, String> {
        val info = context.packageManager.getPackageInfo(context.packageName, 0)
        return mapOf(
            "version" to info.versionName.orEmpty(),
            "build" to PackageInfoCompat.getLongVersionCode(info).toString(),
        )
    }

    fun bind(channel: MethodChannel) {
        channel.setMethodCallHandler { call, result ->
            if (call.method != "readVersion") {
                result.notImplemented()
            } else {
                try {
                    result.success(read())
                } catch (_: PackageManager.NameNotFoundException) {
                    result.error("unavailable", "App version is unavailable", null)
                }
            }
        }
    }
}
