import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'native_socket.dart';
import 'signaling_models.dart';

class MediaEvent {
  const MediaEvent.ready() : packet = null;
  const MediaEvent.packet(this.packet);
  final Uint8List? packet;
}

abstract interface class MediaConnection {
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
        protocol: 'connect.media.v1',
        maximumBytes: 172,
      ),
    );
  }
}

bool validVoicePacket(Uint8List packet) =>
    packet.length == 172 &&
    packet[0] == 0x80 &&
    packet[1] & 0x7f == 0 &&
    packet.sublist(8, 12).any((value) => value != 0);

class _MediaSocket implements MediaConnection {
  _MediaSocket(this.connection);
  final NativeSocket connection;
  @override
  Stream<MediaEvent> get events => connection.socket.map((value) {
    if (value is String) {
      try {
        final parsed = jsonDecode(value);
        if (parsed is Map && parsed.length == 1 && parsed['type'] == 'ready') {
          return const MediaEvent.ready();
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
