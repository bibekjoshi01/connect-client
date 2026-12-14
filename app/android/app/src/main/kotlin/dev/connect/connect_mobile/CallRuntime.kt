package dev.connect.connect_mobile

import android.app.Application
import android.os.Looper
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel

class ConnectApplication : Application() {
    lateinit var calls: CallSystem
    private var engine: FlutterEngine? = null
    var audio: VoiceAudioHost? = null
        private set

    override fun onCreate() {
        super.onCreate()
        calls = CallSystem(this)
    }

    // A call service, not an Activity, owns engine lifetime during an active call.
    fun flutterEngine(): FlutterEngine {
        check(Looper.myLooper() == Looper.getMainLooper())
        engine?.let {
            return it
        }
        val created = FlutterEngine(this)
        engine = created
        AppVersion(this).bind(MethodChannel(created.dartExecutor.binaryMessenger, "connect/app_info"))
        val preferences = AppearancePreferences(this)
        calls.bind(MethodChannel(created.dartExecutor.binaryMessenger, "connect/call_system"))
        audio =
            VoiceAudioHost(
                this,
                MethodChannel(created.dartExecutor.binaryMessenger, "connect/audio"),
                calls,
                preferences::speechDetectionEnabled,
            )
        preferences.bind(MethodChannel(created.dartExecutor.binaryMessenger, "connect/preferences")) {
            audio?.speechDetectionChanged()
        }
        created.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault())
        return created
    }
}
