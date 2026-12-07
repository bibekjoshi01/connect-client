import 'dart:async';
import 'dart:io';

import '../auth/auth_api.dart';
import 'signaling_models.dart';

/// Uses the SDK WebSocket handshake/framing, verified TLS and header-only auth.
/// Never follows redirects or enables compression for credentials/media traffic.
Future<NativeSocket> openNativeSocket({
  required Uri baseUrl,
  required String path,
  required String token,
  required String protocol,
  required int maximumBytes,
  Duration timeout = const Duration(seconds: 10),
  Map<String, String> extraHeaders = const {},
}) async {
  final origin = AuthApi(baseUrl: baseUrl).baseUrl;
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
  final uri = origin
      .resolve(path)
      .replace(scheme: origin.scheme == 'https' ? 'wss' : 'ws');
  var cancelled = false;
  try {
    final future =
        WebSocket.connect(
          uri.toString(),
          protocols: [protocol],
          headers: {
            ...extraHeaders,
            HttpHeaders.authorizationHeader: 'Bearer $token',
          },
          compression: CompressionOptions.compressionOff,
          customClient: _NoRedirectClient(client),
          maxPayloadLength: maximumBytes,
        ).then((socket) {
          if (cancelled) {
            unawaited(socket.close());
            throw const SignalingFailure('timeout');
          }
          return socket;
        });
    final socket = await future.timeout(timeout);
    if (socket.protocol != protocol) {
      unawaited(socket.close());
      throw const SignalingFailure('unavailable');
    }
    socket.pingInterval = const Duration(seconds: 15);
    return NativeSocket(socket, client);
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

class NativeSocket {
  NativeSocket(this.socket, this._client);
  final WebSocket socket;
  final HttpClient _client;
  Future<void> close() async {
    try {
      await socket.close().timeout(const Duration(seconds: 1));
    } catch (_) {
      /* Teardown is best effort; local ownership has already ended. */
    } finally {
      _client.close(force: true);
    }
  }
}

// The pinned SDK only uses openUrl here; unexpected calls fail closed.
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
