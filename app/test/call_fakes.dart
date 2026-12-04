import 'dart:async';

import 'package:connect_mobile/calling/call_controller.dart';
import 'package:connect_mobile/calling/signaling_models.dart';
import 'package:connect_mobile/calling/signaling_transport.dart';

const peerCidn = '9876543210';
const signalCallId = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';

class FakeSignalConnection implements SignalConnection {
  final stream = StreamController<SignalEvent>(sync: true);
  final commands = <Map<String, String>>[];
  bool closed = false;
  void Function(Map<String, String>)? onSend;
  void event(SignalEvent value) => stream.add(value);
  @override
  Stream<SignalEvent> get events => stream.stream;
  @override
  void send(Map<String, String> command) {
    commands.add(command);
    onSend?.call(command);
  }

  @override
  Future<void> close() async {
    closed = true;
    await stream.close();
  }
}

CallSnapshot callSnapshot({
  CallPhase phase = CallPhase.ringing,
  bool incoming = false,
  int version = 1,
  String id = signalCallId,
  String? reason,
}) => CallSnapshot(
  id: id,
  version: version,
  phase: phase,
  incoming: incoming,
  peerCidn: peerCidn,
  peerUsername: 'bob',
  deadline: DateTime.now().add(const Duration(seconds: 30)),
  reason: reason,
);

CallController offlineCalls() => CallController(
  connect: (_) async => throw const SignalingFailure('unavailable'),
);

int _autoCallSequence = 0;

/// Explicit UI fixture, never used by the production app or live calling tests.
CallController responsiveCalls() => CallController(
  connect: (_) async {
    final socket = FakeSignalConnection();
    CallSnapshot? current;
    scheduleMicrotask(() => socket.event(const SignalEvent(type: 'ready')));
    socket.onSend = (command) {
      scheduleMicrotask(() {
        if (socket.closed) return;
        if (command['type'] == 'invite') {
          current = CallSnapshot(
            id: 'aaaaaaaa-aaaa-4aaa-8aaa-${(++_autoCallSequence).toString().padLeft(12, '0')}',
            version: 1,
            phase: CallPhase.ringing,
            incoming: false,
            peerCidn: command['to_cidn']!,
            peerUsername: 'bob',
            deadline: DateTime.now().add(const Duration(seconds: 30)),
          );
        } else {
          final previous = current!;
          current = CallSnapshot(
            id: previous.id,
            version: previous.version + 1,
            phase: command['type'] == 'accept'
                ? CallPhase.accepted
                : CallPhase.ended,
            incoming: previous.incoming,
            peerCidn: previous.peerCidn,
            peerUsername: previous.peerUsername,
            reason: switch (command['type']) {
              'cancel' => 'cancelled',
              'reject' => 'rejected',
              'hangup' => 'hangup',
              _ => null,
            },
          );
        }
        socket.event(SignalEvent(type: 'call', call: current));
        socket.event(
          SignalEvent(
            type: 'ack',
            requestId: command['request_id'],
            callId: current!.id,
          ),
        );
      });
    };
    return socket;
  },
);
