import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Optional local feedback: typing never waits for or depends on Android audio.
class UiSounds {
  static const _channel = MethodChannel('connect/call_system');

  static Future<void> digit(String digit) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await _channel.invokeMethod<void>('keypad', {'digit': digit});
    } on PlatformException {
      // Disabled/unavailable sound must never interrupt input.
    } on MissingPluginException {
      // Host previews and tests have no native audio presenter.
    }
  }
}
