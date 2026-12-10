import '../auth/auth_models.dart';

enum CallPhase { inviting, ringing, accepted, connected, ended }

enum SignalingStatus { offline, connecting, ready }

typedef SignalPeer = ({String cidn, String username});

bool validSignalId(Object? value) =>
    value is String &&
    RegExp(r'^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$').hasMatch(value) &&
    value != '00000000-0000-0000-0000-000000000000';

const signalingErrors = {
  'invalid_request',
  'unavailable',
  'busy',
  'conflict',
  'not_found',
  'rate_limited',
};
const callEndReasons = {
  'rejected',
  'cancelled',
  'hangup',
  'no_answer',
  'setup_timeout',
  'disconnected',
  'server_shutdown',
};

class CallSnapshot {
  const CallSnapshot({
    this.id,
    required this.version,
    required this.phase,
    required this.incoming,
    required this.peerCidn,
    required this.peerUsername,
    this.deadline,
    this.reason,
    this.alerted,
    this.alertToken,
  });
  final String? id;
  final int version;
  final CallPhase phase;
  final bool incoming;
  final String peerCidn;
  final String peerUsername;
  final DateTime? deadline;
  final String? reason;

  /// Null means the server predates device-confirmed alerting.
  final bool? alerted;
  final String? alertToken;

  bool get ended => phase == CallPhase.ended;
  CallSnapshot end(String why, {String? resolvedUsername}) => CallSnapshot(
    id: id,
    version: version,
    phase: CallPhase.ended,
    incoming: incoming,
    peerCidn: peerCidn,
    peerUsername: resolvedUsername ?? peerUsername,
    reason: why,
    alerted: alerted,
  );

  factory CallSnapshot.fromJson(Map<String, dynamic> value) {
    final ended = value['state'] == 'ended';
    _keys(value, {
      'id',
      'version',
      'state',
      'direction',
      'peer',
      'deadline_at',
      if (ended) 'reason',
      if (value.containsKey('alerted')) 'alerted',
      if (value.containsKey('alert_token')) 'alert_token',
    });
    final peer = _parsePeer(value['peer']);
    final phase = switch (value['state']) {
      'ringing' => CallPhase.ringing,
      'accepted' => CallPhase.accepted,
      'connected' => CallPhase.connected,
      'ended' => CallPhase.ended,
      _ => throw const FormatException('Invalid call state'),
    };
    final direction = value['direction'];
    final version = value['version'];
    final alerted = value['alerted'];
    final alertToken = value['alert_token'];
    if (!validSignalId(value['id']) ||
        version is! int ||
        version < 1 ||
        !{'incoming', 'outgoing'}.contains(direction) ||
        (ended && !callEndReasons.contains(value['reason']))) {
      throw const FormatException('Invalid call');
    }
    if ((value.containsKey('alerted') && alerted is! bool) ||
        (value.containsKey('alert_token') &&
            (alertToken is! String ||
                !RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(alertToken) ||
                alerted != false ||
                direction != 'incoming' ||
                phase != CallPhase.ringing))) {
      throw const FormatException('Invalid alert confirmation');
    }
    final deadlineText = value['deadline_at'] as String;
    if (!RegExp(r'(Z|[+-]\d{2}:\d{2})$').hasMatch(deadlineText)) {
      throw const FormatException('Call deadline needs a time zone');
    }
    return CallSnapshot(
      id: value['id'] as String,
      version: version,
      phase: phase,
      incoming: direction == 'incoming',
      peerCidn: peer.cidn,
      peerUsername: peer.username,
      deadline: DateTime.parse(deadlineText).toUtc(),
      reason: value['reason'] as String?,
      alerted: alerted as bool?,
      alertToken: alertToken as String?,
    );
  }
}

class SignalEvent {
  const SignalEvent({
    required this.type,
    this.requestId,
    this.callId,
    this.error,
    this.call,
    this.busyPeer,
  });
  final String type;
  final String? requestId;
  final String? callId;
  final String? error;
  final CallSnapshot? call;
  final SignalPeer? busyPeer;

  factory SignalEvent.fromJson(Map<String, dynamic> value) {
    final type = value['type'];
    SignalPeer? busyPeer;
    switch (type) {
      case 'ready':
        _keys(value, {'type'});
      case 'call':
        _keys(value, {'type', 'call'});
        return SignalEvent(
          type: 'call',
          call: CallSnapshot.fromJson(value['call'] as Map<String, dynamic>),
        );
      case 'ack':
        _keys(value, {'type', 'request_id', 'call_id'});
        if (!validSignalId(value['request_id']) ||
            !validSignalId(value['call_id'])) {
          throw const FormatException('Invalid acknowledgement');
        }
      case 'error':
        _keys(value, {
          'type',
          'request_id',
          'error',
          if (value['error'] == 'busy' && value.containsKey('peer')) 'peer',
        });
        if (!validSignalId(value['request_id']) ||
            !signalingErrors.contains(value['error'])) {
          throw const FormatException('Invalid signaling error');
        }
        if (value.containsKey('peer')) busyPeer = _parsePeer(value['peer']);
      default:
        throw const FormatException('Invalid signaling event');
    }
    return SignalEvent(
      type: type as String,
      requestId: value['request_id'] as String?,
      callId: value['call_id'] as String?,
      error: value['error'] as String?,
      busyPeer: busyPeer,
    );
  }
}

SignalPeer _parsePeer(Object? value) {
  if (value is! Map<String, dynamic>) {
    throw const FormatException('Invalid peer');
  }
  _keys(value, {'cidn', 'username'});
  final cidn = value['cidn'];
  final username = value['username'];
  if (cidn is! String ||
      username is! String ||
      cidnError(cidn) != null ||
      usernameError(username) != null) {
    throw const FormatException('Invalid peer');
  }
  return (cidn: cidn, username: username);
}

void _keys(Map<String, dynamic> value, Set<String> expected) {
  if (value.length != expected.length || !expected.containsAll(value.keys)) {
    throw const FormatException('Invalid signaling fields');
  }
}

class SignalingFailure implements Exception {
  const SignalingFailure(this.code);
  final String code;
  @override
  String toString() => 'SignalingFailure($code)';
}
