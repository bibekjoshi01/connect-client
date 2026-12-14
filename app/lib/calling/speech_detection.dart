import 'package:flutter/services.dart';

enum SpeechInputState { waiting, checking, interrupted }

class SpeechDetectionUpdate {
  const SpeechDetectionUpdate({
    this.score,
    this.unavailable = false,
    this.input,
  });

  final int? score;
  final bool unavailable;
  final SpeechInputState? input;

  static SpeechDetectionUpdate? fromJson(Object? value) {
    if (value is! Map) return null;
    final score = value['score'];
    final unavailable = value['unavailable'];
    final input = switch (value['input']) {
      'waiting' => SpeechInputState.waiting,
      'checking' => SpeechInputState.checking,
      'interrupted' => SpeechInputState.interrupted,
      _ => null,
    };
    if (unavailable is! bool ||
        (score != null &&
            (score is! int || score < 0 || score > 100 || unavailable))) {
      return null;
    }
    return SpeechDetectionUpdate(
      score: score as int?,
      unavailable: unavailable,
      input: input,
    );
  }
}

class SpeechDetectionPreferences {
  const SpeechDetectionPreferences();
  static const _channel = MethodChannel('connect/preferences');

  Future<bool> read() async {
    try {
      return await _channel.invokeMethod<bool>('speechDetectionEnabled') ==
          true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> write(bool enabled) async =>
      await _channel.invokeMethod<bool>('setSpeechDetectionEnabled', enabled) ==
      true;
}
