import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../auth/auth_api.dart';
import 'native_socket.dart';
import 'signaling_models.dart';

const signalingProtocol = 'connect.signaling.v1';

abstract interface class SignalConnection {
  Stream<SignalEvent> get events;
  void send(Map<String, String> command);
  Future<void> close();
}

typedef SignalConnector = Future<SignalConnection> Function(String token);

/// Native WebSocket framing/handshake stays in dart:io. Account TLS/origin policy
/// is shared with AuthApi; credentials never enter a URL or cross a redirect.
class SignalingTransport {
  SignalingTransport({
    required Uri baseUrl,
    this.timeout = const Duration(seconds: 10),
  }) : baseUrl = AuthApi(baseUrl: baseUrl).baseUrl;
  final Uri baseUrl;
  final Duration timeout;

  Future<SignalConnection> connect(String token) async => _SocketConnection(
    await openNativeSocket(
      baseUrl: baseUrl,
      path: '/v1/signaling',
      token: token,
      protocol: signalingProtocol,
      maximumBytes: 4096,
      timeout: timeout,
      extraHeaders: const {
        'X-Connect-Call-Alerts': '1',
        'X-Connect-Busy-Peer': '1',
        'X-Connect-Media-Continuity': '1',
      },
    ),
  );
}

class _SocketConnection implements SignalConnection {
  _SocketConnection(this.connection);
  final NativeSocket connection;
  WebSocket get socket => connection.socket;
  @override
  Stream<SignalEvent> get events => socket.map((raw) {
    try {
      if (raw is! String || utf8.encode(raw).length > 4096) {
        throw const SignalingFailure('unavailable');
      }
      return SignalEvent.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      throw const SignalingFailure('unavailable');
    }
  });
  @override
  void send(Map<String, String> command) {
    if (socket.readyState != WebSocket.open) {
      throw const SignalingFailure('unavailable');
    }
    final raw = jsonEncode(command);
    if (utf8.encode(raw).length > 1024) {
      throw const SignalingFailure('invalid_request');
    }
    socket.add(raw);
  }

  @override
  Future<void> close() => connection.close();
}
