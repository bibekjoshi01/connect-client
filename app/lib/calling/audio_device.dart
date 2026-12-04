import 'dart:async';

import 'package:flutter/services.dart';

class AudioEvent {
  const AudioEvent(this.callId, {this.packet, this.error, this.muted});
  final String callId;
  final Uint8List? packet;
  final String? error;
  final bool? muted;
}

abstract interface class AudioDevice {
  Stream<AudioEvent> get events;
  Future<bool> permission();
  Future<bool> start(
    String callId, {
    required int ssrc,
    required int sequence,
    required int timestamp,
  });
  Future<bool> receive(String callId, Uint8List packet);
  Future<bool> mute(String callId, bool value);
  Future<bool> speaker(String callId, bool value);
  Future<void> stop(String callId);
  void dispose();
}

class NativeAudioDevice implements AudioDevice {
  NativeAudioDevice({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('connect/audio') {
    _channel.setMethodCallHandler((call) async {
      final args = call.arguments;
      if (args is! Map || args['call_id'] is! String) return;
      final id = args['call_id'] as String;
      if (call.method == 'packet' && args['value'] is Uint8List) {
        final packet = args['value'] as Uint8List;
        if (packet.length == 172) _events.add(AudioEvent(id, packet: packet));
      } else if (call.method == 'mute' && args['value'] is bool) {
        _events.add(AudioEvent(id, muted: args['value'] as bool));
      } else if (call.method == 'error') {
        _events.add(AudioEvent(id, error: 'interrupted'));
      }
    });
  }
  final MethodChannel _channel;
  final _events = StreamController<AudioEvent>.broadcast(sync: true);
  @override
  Stream<AudioEvent> get events => _events.stream;
  @override
  Future<bool> permission() async =>
      await _channel.invokeMethod<bool>('permission') == true;
  @override
  Future<bool> start(
    String callId, {
    required int ssrc,
    required int sequence,
    required int timestamp,
  }) async =>
      await _channel.invokeMethod<bool>('start', {
        'call_id': callId,
        'ssrc': ssrc,
        'sequence': sequence,
        'timestamp': timestamp,
      }) ??
      false;
  @override
  Future<bool> receive(String callId, Uint8List packet) async =>
      await _channel.invokeMethod<bool>('receive', {
        'call_id': callId,
        'packet': packet,
      }) ==
      true;
  @override
  Future<bool> mute(String callId, bool value) async =>
      await _channel.invokeMethod<bool>('mute', {
        'call_id': callId,
        'muted': value,
      }) ==
      true;
  @override
  Future<bool> speaker(String callId, bool value) async =>
      await _channel.invokeMethod<bool>('speaker', {
        'call_id': callId,
        'speaker': value,
      }) ==
      true;
  @override
  Future<void> stop(String callId) async {
    await _channel.invokeMethod<void>('stop', {'call_id': callId});
  }

  @override
  void dispose() {
    _channel.setMethodCallHandler(null);
    unawaited(_events.close());
  }
}
