import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:connect_mobile/calling/media_transport.dart';
import 'package:connect_mobile/calling/signaling_models.dart';
import 'package:flutter_test/flutter_test.dart';

import 'auth_fakes.dart';
import 'call_fakes.dart';

void main() {
  test('real media WebSocket negotiates auth/profile and exchanges opaque binary ciphertext', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      expect(
        request.headers.value('sec-websocket-protocol'),
        'connect.media.e2ee.v2',
      );
      expect(request.uri.path, '/v1/calls/$signalCallId/media');
      expect(request.uri.hasQuery, isFalse);
      expect(request.headers.value('authorization'), 'Bearer $testToken');
      final socket = await WebSocketTransformer.upgrade(
        request,
        protocolSelector: (protocols) => protocols.single,
      );
      addTearDown(() => socket.close());
      socket.add(jsonEncode({'type': 'ready'}));
      socket.listen((packet) => socket.add(packet));
    });
    final connection = await MediaTransport(
      Uri.parse('http://127.0.0.1:${server.port}'),
    ).connect(testToken, signalCallId);
    addTearDown(connection.close);
    final ready = Completer<void>(), packet = Completer<MediaEvent>();
    final sub = connection.events.listen((event) {
      if (event.packet == null) {
        ready.complete();
      } else {
        packet.complete(event);
      }
    });
    addTearDown(sub.cancel);
    await ready.future;
    final outgoing = Uint8List.fromList(List.generate(512, (i) => i & 255));
    await connection.send(outgoing);
    expect((await packet.future).packet, outgoing);
  });

  test('unexpected text and unsupported media packets are rejected', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      final socket = await WebSocketTransformer.upgrade(
        request,
        protocolSelector: (protocols) => protocols.single,
      );
      addTearDown(() => socket.close());
      socket.add('{"type":"untrusted","payload":"never echo"}');
    });
    final connection = await MediaTransport(
      Uri.parse('http://127.0.0.1:${server.port}'),
    ).connect(testToken, signalCallId);
    addTearDown(connection.close);
    await expectLater(
      connection.events.first,
      throwsA(isA<SignalingFailure>()),
    );
    final bad = Uint8List(0);
    await expectLater(connection.send(bad), throwsA(isA<SignalingFailure>()));
    await expectLater(
      connection.send(Uint8List(18433)),
      throwsA(isA<SignalingFailure>()),
    );
  });
}
