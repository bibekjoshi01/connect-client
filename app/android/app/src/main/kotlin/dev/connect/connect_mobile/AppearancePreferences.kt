package dev.connect.connect_mobile

import android.content.Context
import io.flutter.plugin.common.MethodChannel

/** Non-sensitive preferences scoped to this phone. */
internal class AppearancePreferences(context: Context) {
    private val preferences = context.getSharedPreferences("app_preferences", Context.MODE_PRIVATE)
    private val modes = setOf("light", "dark", "system")

    fun readTheme(): String = preferences.getString("theme", null)?.takeIf { it in modes } ?: "system"

    fun writeTheme(mode: String?): Boolean =
        mode in modes && preferences.edit().putString("theme", mode).commit()

    fun bind(channel: MethodChannel) {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "readTheme" -> result.success(readTheme())
                "writeTheme" -> result.success(writeTheme(call.arguments as? String))
                "shareCallQuality" -> result.success(preferences.getBoolean("share_call_quality", false))
                "setShareCallQuality" -> {
                    val enabled = call.arguments as? Boolean
                    result.success(enabled != null &&
                        preferences.edit().putBoolean("share_call_quality", enabled).commit())
                }
                else -> result.notImplemented()
            }
        }
    }
}
