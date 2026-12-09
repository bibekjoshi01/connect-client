import 'dart:async';

import 'package:connect_mobile/calling/call_controller.dart';
import 'package:connect_mobile/calling/signaling_models.dart';
import 'package:flutter_test/flutter_test.dart';

import 'auth_fakes.dart';
import 'call_fakes.dart';

Future<void> tick() => Future<void>.delayed(Duration.zero);
Future<(CallController, FakeSignalConnection)> ready({
  Duration? timeout,
}) async {
  final socket = FakeSignalConnection();
  final controller = CallController(
    connect: (_) async => socket,
    commandTimeout: timeout ?? const Duration(seconds: 10),
  );
  addTearDown(controller.dispose);
  controller.setSession(testSession());
  await tick();
  socket.event(const SignalEvent(type: 'ready'));
  expect(controller.status, SignalingStatus.ready);
  return (controller, socket);
}

void ack(FakeSignalConnection socket) => socket.event(
  SignalEvent(
    type: 'ack',
    requestId: socket.commands.last['request_id'],
    callId: signalCallId,
  ),
);

void main() {
  test(
    'established signaling recovers only from a newer authenticated snapshot',
    () async {
      final sockets = <FakeSignalConnection>[];
      final calls = CallController(
        connect: (_) async {
          final socket = FakeSignalConnection();
          sockets.add(socket);
          return socket;
        },
        retryDelay: const Duration(milliseconds: 10),
      );
      calls.setSession(testSession());
      await tick();
      sockets[0].event(const SignalEvent(type: 'ready'));
      sockets[0].event(SignalEvent(type: 'call', call: callSnapshot()));
      sockets[0].event(
        SignalEvent(
          type: 'call',
          call: callSnapshot(phase: CallPhase.connected, version: 2),
        ),
      );
      await sockets[0].stream.close();
      await tick();
      expect(calls.recovering, isTrue);
      expect(calls.call?.ended, isFalse);
      await Future<void>.delayed(const Duration(milliseconds: 15));
      sockets[1].event(const SignalEvent(type: 'ready'));
      expect(calls.recovering, isTrue);
      sockets[1].event(
        SignalEvent(
          type: 'call',
          call: callSnapshot(phase: CallPhase.connected, version: 3),
        ),
      );
      expect(calls.recovering, isFalse);
      expect(calls.call?.id, signalCallId);
      expect(sockets.expand((s) => s.commands), isEmpty);
      calls.dispose();
      await tick();
    },
  );

  test('recovery ends on deadline, logout, or local hangup and never retries commands', () async {
    for (final stop in ['deadline', 'logout', 'hangup']) {
      final sockets = <FakeSignalConnection>[];
      final calls = CallController(
        connect: (_) async {
          final socket = FakeSignalConnection();
          sockets.add(socket);
          return socket;
        },
        resumeTimeout: const Duration(milliseconds: 100),
        retryDelay: const Duration(milliseconds: 10),
      );
      calls.setSession(testSession());
      await tick();
      sockets[0].event(const SignalEvent(type: 'ready'));
      sockets[0].event(SignalEvent(type: 'call', call: callSnapshot()));
      sockets[0].event(
        SignalEvent(
          type: 'call',
          call: callSnapshot(phase: CallPhase.connected, version: 2),
        ),
      );
      await sockets[0].stream.close();
      await tick();
      if (stop == 'logout') {
        calls.setSession(null);
      } else if (stop == 'hangup') {
        calls.end();
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(calls.recovering, isFalse);
      expect(calls.call == null || calls.call!.ended, isTrue);
      expect(sockets.expand((s) => s.commands), isEmpty);
      calls.dispose();
      await tick();
    }
  });

  test('invite/accept/hangup use only authoritative server state', () async {
    final (calls, socket) = await ready();
    calls.invite(peerCidn);
    expect(calls.call!.phase, CallPhase.inviting);
    expect(socket.commands.single['to_cidn'], peerCidn);
    expect(validSignalId(socket.commands.single['request_id']), isTrue);
    socket.event(SignalEvent(type: 'call', call: callSnapshot()));
    ack(socket);
    expect(calls.call!.phase, CallPhase.ringing);
    calls.accept();
    expect(socket.commands.length, 1); // Caller cannot accept its own invite.
    socket.event(
      SignalEvent(
        type: 'call',
        call: callSnapshot(phase: CallPhase.accepted, version: 2),
      ),
    );
    expect(calls.call!.phase, CallPhase.accepted);
    calls.end();
    expect(socket.commands.last['type'], 'hangup');
    expect(calls.call!.ended, isFalse);
    socket.event(
      SignalEvent(
        type: 'call',
        call: callSnapshot(
          phase: CallPhase.ended,
          version: 3,
          reason: 'hangup',
        ),
      ),
    );
    expect(calls.call!.ended, isTrue);
    expect(calls.busy, isFalse);
    calls.dismiss();
    expect(calls.call, isNull);
  });

  test('callee accepts/rejects and caller cancels while ringing', () async {
    final (calls, socket) = await ready();
    socket.event(SignalEvent(type: 'call', call: callSnapshot(incoming: true)));
    calls.accept();
    expect(socket.commands.single['type'], 'accept');
    ack(socket);
    calls.end();
    expect(socket.commands.last['type'], 'reject');
    socket.event(
      SignalEvent(
        type: 'call',
        call: callSnapshot(
          incoming: true,
          phase: CallPhase.ended,
          version: 2,
          reason: 'rejected',
        ),
      ),
    );
    ack(socket);
    calls.invite(peerCidn);
    const next = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
    socket.event(
      SignalEvent(
        type: 'call',
        call: callSnapshot(id: next),
      ),
    );
    socket.event(
      SignalEvent(
        type: 'ack',
        requestId: socket.commands.last['request_id'],
        callId: next,
      ),
    );
    calls.end();
    expect(socket.commands.last['type'], 'cancel');
  });

  test('a terminal acknowledgement without the required end snapshot closes the call', () async {
    final (calls, socket) = await ready();
    socket.event(SignalEvent(type: 'call', call: callSnapshot(incoming: true)));
    calls.end();
    ack(socket);
    expect(calls.call!.ended, isTrue);
    expect(socket.closed, isTrue);
    expect(socket.commands.length, 1);
  });

  test('busy/unavailable errors terminate only the pending draft', () async {
    final (calls, socket) = await ready();
    for (final error in ['busy', 'unavailable', 'rate_limited']) {
      calls.invite(peerCidn);
      socket.event(
        SignalEvent(
          type: 'error',
          requestId: socket.commands.last['request_id'],
          error: error,
        ),
      );
      expect(calls.call!.reason, error);
      expect(calls.call!.ended, isTrue);
      expect(calls.status, SignalingStatus.ready);
    }
  });

  test(
    'stale versions and old terminal events cannot overwrite another call',
    () async {
      final (calls, socket) = await ready();
      socket.event(
        SignalEvent(type: 'call', call: callSnapshot(incoming: true)),
      );
      socket.event(
        SignalEvent(
          type: 'call',
          call: callSnapshot(
            incoming: true,
            phase: CallPhase.accepted,
            version: 2,
          ),
        ),
      );
      socket.event(
        SignalEvent(type: 'call', call: callSnapshot(incoming: true)),
      );
      expect(calls.call!.phase, CallPhase.accepted);
      socket.event(
        SignalEvent(
          type: 'call',
          call: callSnapshot(
            phase: CallPhase.ended,
            version: 4,
            id: 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
            reason: 'hangup',
          ),
        ),
      );
      expect(calls.call!.id, signalCallId);
    },
  );

  test('simultaneous invite error cannot erase a real incoming call', () async {
    final (calls, socket) = await ready();
    calls.invite(peerCidn);
    socket.event(SignalEvent(type: 'call', call: callSnapshot(incoming: true)));
    socket.event(
      SignalEvent(
        type: 'error',
        requestId: socket.commands.last['request_id'],
        error: 'busy',
      ),
    );
    expect(calls.call!.incoming, isTrue);
    expect(calls.call!.ended, isFalse);
    expect(calls.message, isNull);
    expect(calls.busy, isFalse);
  });

  test(
    'lost ack times out, closes connection and never retries mutation',
    () async {
      final (calls, socket) = await ready(
        timeout: const Duration(milliseconds: 20),
      );
      calls.invite(peerCidn);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(calls.status, SignalingStatus.offline);
      expect(calls.call!.reason, 'timeout');
      expect(socket.closed, isTrue);
      expect(socket.commands.length, 1);
    },
  );

  test(
    'logout while connecting closes the late connection without restoring it',
    () async {
      final opened = Completer<FakeSignalConnection>();
      final calls = CallController(connect: (_) => opened.future);
      addTearDown(calls.dispose);
      calls.setSession(testSession());
      calls.setSession(null);
      final socket = FakeSignalConnection();
      opened.complete(socket);
      await tick();
      expect(socket.closed, isTrue);
      expect(calls.status, SignalingStatus.offline);
      expect(calls.call, isNull);
      // Closing an unlistened test stream otherwise waits for a listener.
      await socket.events.drain<void>();
    },
  );

  test(
    'background disconnects the call, resume reconnects with a fresh socket',
    () async {
      final sockets = <FakeSignalConnection>[];
      final calls = CallController(
        connect: (_) async {
          final socket = FakeSignalConnection();
          sockets.add(socket);
          return socket;
        },
      );
      addTearDown(calls.dispose);
      calls.setSession(testSession());
      await tick();
      sockets.last.event(const SignalEvent(type: 'ready'));
      sockets.last.event(
        SignalEvent(type: 'call', call: callSnapshot(incoming: true)),
      );
      calls.setForeground(false);
      expect(calls.call!.reason, 'disconnected');
      expect(calls.status, SignalingStatus.offline);
      calls.setForeground(true);
      await tick();
      expect(sockets.length, 2);
      sockets.last.event(const SignalEvent(type: 'ready'));
      expect(calls.status, SignalingStatus.ready);
      expect(calls.call!.ended, isTrue);
      sockets.last.event(
        SignalEvent(
          type: 'call',
          call: callSnapshot(
            incoming: true,
            phase: CallPhase.ended,
            version: 2,
            reason: 'cancelled',
          ),
        ),
      );
      expect(calls.status, SignalingStatus.ready);
      expect(calls.call!.reason, 'cancelled');
      expect(sockets.last.commands, isEmpty);
    },
  );

  test(
    'session change clears peer data and old socket events cannot win',
    () async {
      final (calls, socket) = await ready();
      socket.event(
        SignalEvent(type: 'call', call: callSnapshot(incoming: true)),
      );
      calls.setSession(null);
      expect(calls.call, isNull);
      expect(calls.status, SignalingStatus.offline);
      expect(socket.closed, isTrue);
    },
  );

  test(
    'ready handshake is required and invalid local CIDNs never go on wire',
    () async {
      final (calls, socket) = await ready();
      for (final cidn in ['1111111111', testCidn, '123']) {
        calls.invite(cidn);
      }
      expect(socket.commands, isEmpty);
      socket.event(const SignalEvent(type: 'ready'));
      expect(calls.status, SignalingStatus.offline);
    },
  );

  test(
    'cancel before invite reply disconnects the uncertain server operation',
    () async {
      final (calls, socket) = await ready();
      calls.invite(peerCidn);
      calls.end();
      expect(calls.call!.reason, 'cancelled');
      expect(socket.closed, isTrue);
      expect(socket.commands.length, 1);
    },
  );
}
