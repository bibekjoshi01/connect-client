import 'dart:async';

import 'package:flutter/services.dart';

import 'call_quality.dart';

class AudioSecurity {
  const AudioSecurity({
    required this.local,
    required this.peer,
    this.verified = false,
    this.changed = false,
    this.comparison,
    this.compared = false,
  });
  final String local, peer;
  final bool verified, changed;
  final String? comparison;
  final bool compared;
}

class CallAudioContext {
  const CallAudioContext({
    required this.origin,
    required this.accountId,
    required this.localCidn,
    required this.peerCidn,
    required this.incoming,
  });
  final String origin, accountId, localCidn, peerCidn;
  final bool incoming;
  Map<String, dynamic> toJson() => {
    'origin': origin,
    'account_id': accountId,
    'local_cidn': localCidn,
    'peer_cidn': peerCidn,
    'incoming': incoming,
  };
}

class AudioEvent {
  const AudioEvent(
    this.callId, {
    this.packet,
    this.error,
    this.muted,
    this.security,
    this.mediaReceived = false,
    this.quality,
  });
  final String callId;
  final Uint8List? packet;
  final String? error;
  final bool? muted;
  final AudioSecurity? security;
  final bool mediaReceived;
  final CallQuality? quality;
}

abstract interface class AudioDevice {
  Stream<AudioEvent> get events;
  Future<bool> permission();
  Future<bool> start(
    String callId, {
    required int ssrc,
    required int sequence,
    required int timestamp,
    required CallAudioContext context,
  });
  Future<void> transportReady(String callId, {String? iceConfig});
  Future<void> verifyPeer(
    String callId,
    CallAudioContext context,
    String fingerprint, {
    required bool replace,
    String? comparison,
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
        if (packet.isNotEmpty && packet.length <= 18432) {
          _events.add(AudioEvent(id, packet: packet));
        }
      } else if ((call.method == 'security' || call.method == 'keyChanged') &&
          args['value'] is Map) {
        final value = args['value'] as Map;
        final local = value['local'], peer = value['peer'];
        final comparison = value['comparison'];
        if (local is String &&
            peer is String &&
            RegExp(r'^[0-9a-f]{64}$').hasMatch(local) &&
            RegExp(r'^[0-9a-f]{64}$').hasMatch(peer) &&
            (comparison == null ||
                comparison is String &&
                    RegExp(r'^[0-9a-f]{24}$').hasMatch(comparison))) {
          _events.add(
            AudioEvent(
              id,
              security: AudioSecurity(
                local: local,
                peer: peer,
                verified: value['verified'] == true,
                changed: call.method == 'keyChanged',
                comparison: call.method == 'keyChanged'
                    ? null
                    : comparison as String?,
              ),
            ),
          );
        }
      } else if (call.method == 'udpAudio') {
        _events.add(AudioEvent(id, mediaReceived: true));
      } else if (call.method == 'quality') {
        final quality = CallQuality.fromJson(args['value']);
        if (quality != null) _events.add(AudioEvent(id, quality: quality));
      } else if (call.method == 'mute' && args['value'] is bool) {
        _events.add(AudioEvent(id, muted: args['value'] as bool));
      } else if (call.method == 'error') {
        _events.add(
          AudioEvent(
            id,
            error: switch (args['value']) {
              'security' => 'security',
              'audio_start' => 'audio_start',
              _ => 'interrupted',
            },
          ),
        );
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
    required CallAudioContext context,
  }) async =>
      await _channel.invokeMethod<bool>('start', {
        'call_id': callId,
        'ssrc': ssrc,
        'sequence': sequence,
        'timestamp': timestamp,
        ...context.toJson(),
      }) ??
      false;
  @override
  Future<void> transportReady(String callId, {String? iceConfig}) async {
    await _channel.invokeMethod<bool>('mediaReady', {
      'call_id': callId,
      'ice': ?iceConfig,
    });
  }

  @override
  Future<void> verifyPeer(
    String callId,
    CallAudioContext context,
    String fingerprint, {
    required bool replace,
    String? comparison,
  }) async {
    final saved = await _channel.invokeMethod<bool>('verifyPeer', {
      'call_id': callId,
      ...context.toJson(),
      'fingerprint': fingerprint,
      'replace': replace,
      'comparison': comparison,
    });
    if (saved != true) throw StateError('Verification was not saved');
  }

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
