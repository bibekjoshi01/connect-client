import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../auth/auth_api.dart';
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

  Future<SignalConnection> connect(String token) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    final uri = baseUrl
        .resolve('/v1/signaling')
        .replace(scheme: baseUrl.scheme == 'https' ? 'wss' : 'ws');
    var cancelled = false;
    try {
      final future =
          WebSocket.connect(
            uri.toString(),
            protocols: const [signalingProtocol],
            headers: {HttpHeaders.authorizationHeader: 'Bearer $token'},
            compression: CompressionOptions.compressionOff,
            customClient: _NoRedirectClient(client),
            maxPayloadLength: 4096,
          ).then((socket) {
            if (cancelled) {
              unawaited(socket.close());
              throw const SignalingFailure('timeout');
            }
            return socket;
          });
      final socket = await future.timeout(timeout);
      if (socket.protocol != signalingProtocol) {
        unawaited(socket.close());
        throw const SignalingFailure('unavailable');
      }
      socket.pingInterval = const Duration(seconds: 15);
      return _SocketConnection(socket, client);
    } on WebSocketException catch (error) {
      cancelled = true;
      client.close(force: true);
      throw SignalingFailure(
        error.httpStatusCode == 401 ? 'unauthorized' : 'unavailable',
      );
    } on TimeoutException {
      cancelled = true;
      client.close(force: true);
      throw const SignalingFailure('timeout');
    } catch (_) {
      cancelled = true;
      client.close(force: true);
      throw const SignalingFailure('unavailable');
    }
  }
}

// The pinned SDK's WebSocket.connect uses only openUrl on its custom client.
// Fail closed on unexpected SDK calls instead of silently following redirects.
class _NoRedirectClient implements HttpClient {
  _NoRedirectClient(this.inner);
  final HttpClient inner;
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    final request = await inner.openUrl(method, url);
    request.followRedirects = false;
    return request;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _SocketConnection implements SignalConnection {
  _SocketConnection(this.socket, this.client);
  final WebSocket socket;
  final HttpClient client;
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
  Future<void> close() async {
    try {
      await socket.close().timeout(const Duration(seconds: 1));
    } catch (_) {
      // Closing is best effort; the connection is no longer authoritative locally.
    } finally {
      client.close(force: true);
    }
  }
}
