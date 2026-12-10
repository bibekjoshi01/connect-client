import 'package:flutter/services.dart';

/// Read the installed package, so Settings also reflects build-time overrides.
abstract final class AppVersion {
  static const _channel = MethodChannel('connect/app_info');

  static Future<String?> read() async {
    try {
      final info = await _channel.invokeMapMethod<String, String>(
        'readVersion',
      );
      final version = info?['version'];
      if (version == null || version.isEmpty) return null;
      final build = info?['build'];
      return build == null || build.isEmpty ? version : '$version ($build)';
    } catch (_) {
      return null;
    }
  }
}
