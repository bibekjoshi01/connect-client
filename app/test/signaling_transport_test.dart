import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:connect_mobile/calling/signaling_models.dart';
import 'package:connect_mobile/calling/signaling_transport.dart';
import 'package:flutter_test/flutter_test.dart';

import 'auth_fakes.dart';

void main() {
  test(
    'real WebSocket sends header auth/subprotocol and bounded commands',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final command = Completer<Map<String, dynamic>>();
      server.listen((request) async {
        expect(request.uri.toString(), '/v1/signaling');
        expect(request.headers.value('authorization'), 'Bearer $testToken');
        expect(request.headers.value('origin'), isNull);
        expect(request.headers.value('x-connect-busy-peer'), '1');
        final socket = await WebSocketTransformer.upgrade(
          request,
          protocolSelector: (protocols) => protocols.single,
        );
        addTearDown(() => socket.close());
        socket.add(jsonEncode({'type': 'ready'}));
        socket.listen(
          (raw) => command.complete(
            jsonDecode(raw as String) as Map<String, dynamic>,
          ),
        );
      });
      final connection = await SignalingTransport(
        baseUrl: Uri.parse('http://127.0.0.1:${server.port}'),
      ).connect(testToken);
      addTearDown(connection.close);
      expect((await connection.events.first).type, 'ready');
      connection.send({
        'type': 'invite',
        'request_id': '11111111-1111-4111-8111-111111111111',
        'to_cidn': '9876543210',
      });
      expect((await command.future)['to_cidn'], '9876543210');
    },
  );

  test('redirects cannot carry a token to another endpoint', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    var requests = 0;
    server.listen((request) async {
      requests++;
      request.response.statusCode = HttpStatus.temporaryRedirect;
      request.response.headers.set('location', '/must-not-follow');
      await request.response.close();
    });
    final transport = SignalingTransport(
      baseUrl: Uri.parse('http://127.0.0.1:${server.port}'),
    );
    await expectLater(
      transport.connect(testToken),
      throwsA(isA<SignalingFailure>()),
    );
    expect(requests, 1);
  });

  test('unauthorized handshake is sanitized for auth validation', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      request.response.statusCode = 401;
      request.response.write('untrusted body $testToken');
      await request.response.close();
    });
    await expectLater(
      SignalingTransport(baseUrl: Uri.parse('http://127.0.0.1:${server.port}'))
          .connect(testToken),
      throwsA(
        isA<SignalingFailure>().having(
          (e) => e.toString(),
          'safe error',
          'SignalingFailure(unauthorized)',
        ),
      ),
    );
  });

  test('connection deadlines bound a stalled handshake', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) {});
    await expectLater(
      SignalingTransport(
        baseUrl: Uri.parse('http://127.0.0.1:${server.port}'),
        timeout: const Duration(milliseconds: 50),
      ).connect(testToken),
      throwsA(isA<SignalingFailure>()),
    );
  });

  test('origin validation matches account transport', () {
    for (final url in [
      'http://example.com',
      'https://user:password@example.com',
      'https://example.com/path',
      'https://example.com?token=secret',
    ]) {
      expect(
        () => SignalingTransport(baseUrl: Uri.parse(url)),
        throwsArgumentError,
      );
    }
  });

  test('call payloads preserve zeros and reject malformed state/identity', () {
    final value = <String, dynamic>{
      'id': 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
      'version': 1,
      'state': 'ringing',
      'direction': 'incoming',
      'peer': {'cidn': testCidn, 'username': 'alice'},
      'deadline_at': '2026-12-04T10:00:30Z',
    };
    expect(CallSnapshot.fromJson(value).peerCidn, testCidn);
    expect(CallSnapshot.fromJson(value).alerted, isNull);
    final proof = List.filled(43, 'A').join();
    final pending = CallSnapshot.fromJson({
      ...value,
      'alerted': false,
      'alert_token': proof,
    });
    expect(pending.alertToken, proof);
    expect(pending.end('cancelled').alertToken, isNull);
    expect(CallSnapshot.fromJson({...value, 'alerted': true}).alerted, isTrue);
    expect(
      CallSnapshot.fromJson({...value, 'state': 'connected'}).phase,
      CallPhase.connected,
    );
    for (final replacement in [
      {'state': 'invented'},
      {'direction': 'anything'},
      {'version': 0},
      {
        'peer': {'cidn': '0000000000', 'username': 'alice'},
      },
      {'reason': 'forged'},
      {'alerted': 'true'},
      {'alerted': false, 'alert_token': 'bad'},
      {'alerted': true, 'alert_token': proof},
      {'alerted': false, 'alert_token': proof, 'direction': 'outgoing'},
      {'alerted': false, 'alert_token': proof, 'state': 'accepted'},
    ]) {
      expect(
        () => CallSnapshot.fromJson({...value, ...replacement}),
        throwsA(anything),
      );
    }
    expect(
      () => SignalEvent.fromJson({
        'type': 'ack',
        'request_id': 'bad',
        'call_id': value['id'],
      }),
      throwsA(anything),
    );
    expect(
      () => SignalEvent.fromJson({'type': 'ready', 'token': testToken}),
      throwsA(anything),
    );
  });
}
