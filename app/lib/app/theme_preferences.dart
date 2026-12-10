import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Non-sensitive, app-wide appearance choice, independent of account sessions.
class ThemePreferences {
  const ThemePreferences({
    this.channel = const MethodChannel('connect/preferences'),
  });

  final MethodChannel channel;

  Future<ThemeMode> read() async {
    try {
      return switch (await channel.invokeMethod<String>('readTheme')) {
        'dark' => ThemeMode.dark,
        'system' => ThemeMode.system,
        _ => ThemeMode.light,
      };
    } catch (_) {
      return ThemeMode.light;
    }
  }

  Future<void> write(ThemeMode mode) async {
    final saved = await channel.invokeMethod<bool>('writeTheme', mode.name);
    if (saved != true) throw StateError('Appearance could not be saved');
  }
}
