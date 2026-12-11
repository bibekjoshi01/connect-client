import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'native_socket.dart';
import 'signaling_models.dart';

class MediaEvent {
  const MediaEvent.ready({this.iceConfig}) : packet = null;
  const MediaEvent.packet(this.packet) : iceConfig = null;
  final Uint8List? packet;
  final String? iceConfig;
}

abstract interface class MediaConnection {
  /// Ordered, single-subscription input with backpressure to the transport.
  Stream<MediaEvent> get events;
  Future<void> send(Uint8List packet);
  Future<void> close();
}

typedef MediaConnector = Future<MediaConnection> Function(
  String token,
  String callId,
);

class MediaTransport {
  MediaTransport(this.baseUrl);
  final Uri baseUrl;
  Future<MediaConnection> connect(String token, String callId) async {
    if (!validSignalId(callId)) throw const SignalingFailure('invalid_request');
    return _MediaSocket(
      await openNativeSocket(
        baseUrl: baseUrl,
        path: '/v1/calls/$callId/media',
        token: token,
        protocol: 'connect.media.e2ee.v2',
        maximumBytes: 18432,
        extraHeaders: const {'X-Connect-UDP': '1'},
      ),
    );
  }
}

// Transport bounds only. Native endpoint TLS authenticates/decrypts these bytes;
// Dart and the relay must never treat this check as media authentication.
bool validVoicePacket(Uint8List packet) =>
    packet.isNotEmpty && packet.length <= 18432;

class _MediaSocket implements MediaConnection {
  _MediaSocket(this.connection);
  final NativeSocket connection;
  @override
  Stream<MediaEvent> get events => connection.socket.map((value) {
    if (value is String) {
      try {
        final parsed = jsonDecode(value);
        if (parsed is Map && parsed['type'] == 'ready') {
          if (parsed.length == 1) return const MediaEvent.ready();
          final ice = parsed['ice'];
          if (parsed.length == 2 &&
              ice is Map<String, dynamic> &&
              ice.length == 4 &&
              {'stun', 'turn', 'username', 'credential'}.every(
                (key) =>
                    ice[key] is String && (ice[key] as String).length <= 256,
              )) {
            final config = jsonEncode(ice);
            if (utf8.encode(config).length <= 1024) {
              return MediaEvent.ready(iceConfig: config);
            }
          }
        }
      } catch (_) {
        /* Reject all unrecognized text, without exposing its contents. */
      }
      throw const SignalingFailure('unavailable');
    }
    if (value is! List<int>) throw const SignalingFailure('unavailable');
    final packet = Uint8List.fromList(value);
    if (!validVoicePacket(packet)) throw const SignalingFailure('unavailable');
    return MediaEvent.packet(packet);
  });
  @override
  Future<void> send(Uint8List packet) async {
    if (!validVoicePacket(packet) ||
        connection.socket.readyState != WebSocket.open) {
      throw const SignalingFailure('unavailable');
    }
    await connection.socket
        .addStream(Stream<Uint8List>.value(packet))
        .timeout(const Duration(seconds: 2));
  }

  @override
  Future<void> close() => connection.close();
}
