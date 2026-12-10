import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../auth/auth_models.dart';
import 'signaling_models.dart';
import 'signaling_transport.dart';

typedef _LookedUpCall = ({CallSnapshot call, int epoch});

/// Owns one foreground connection and one server-authoritative call. No command
/// retries, media state, audio timers, or background-delivery promises live here.
class CallController extends ChangeNotifier {
  CallController({
    required this.connect,
    this.onSessionCheck,
    this.commandTimeout = const Duration(seconds: 10),
    this.resumeTimeout = const Duration(seconds: 8),
    this.retryDelay = const Duration(milliseconds: 300),
  });
  final SignalConnector connect;
  final VoidCallback? onSessionCheck;
  final Duration commandTimeout, resumeTimeout, retryDelay;
  AccountSession? _session;
  SignalConnection? _connection;
  StreamSubscription<SignalEvent>? _subscription;
  Timer? _deadline, _retry, _resumeDeadline;
  bool _restoring = false, _ending = false;
  bool get ending => _ending;
  int _resumeAttempts = 0;
  bool get recovering => _restoring;
  String? _pendingId;
  String? _pendingType;
  String? _pendingCallId;
  int _epoch = 0;
  int? _callSnapshotEpoch;
  bool _foreground = true;
  String? _notificationWakeCallId;
  ({String id, Completer<_LookedUpCall?> result})? _incomingLookup;
  bool _disposed = false;
  SignalingStatus _status = SignalingStatus.offline;
  CallSnapshot? _call;
  String? _message;

  SignalingStatus get status => _status;
  CallSnapshot? get call => _call;
  String? get message => _message;
  bool get busy => _pendingId != null;

  /// Retained/local terminal state is not authority for a notification action
  /// after reconnect. Wait for a call snapshot on the current authenticated leg.
  bool get hasCurrentCallSnapshot =>
      _status == SignalingStatus.ready && _callSnapshotEpoch == _epoch;

  void _emit() {
    if (!_disposed) notifyListeners();
  }

  void setSession(AccountSession? session) {
    if (_disposed) return;
    if (session != null && !session.expiresAt.isAfter(DateTime.now())) {
      session = null;
    }
    if (_session?.token == session?.token) {
      _session = session;
      return;
    }
    if (_incomingLookup case final lookup? when _session != null) {
      if (!lookup.result.isCompleted) lookup.result.complete(null);
    }
    _session = session;
    _cancelResume();
    _resetTransport();
    _call = null;
    _ending = false;
    _message = null;
    _emit();
    if (session != null) reconnect();
  }

  void setForeground(bool value) {
    if (_disposed || _foreground == value) return;
    _foreground = value;
    if (!value && _notificationWakeCallId == null && _incomingLookup == null) {
      _lost('disconnected', checkSession: false);
    } else {
      reconnect();
    }
  }

  // An explicit notification End may briefly restore signaling in the
  // background. The platform owns the deadline and ends this wake on completion.
  void setNotificationWake(String? callId) {
    if (_disposed || _notificationWakeCallId == callId) return;
    _notificationWakeCallId = callId;
    if (callId != null) {
      if (!_foreground) reconnect();
    } else if (!_foreground && _incomingLookup == null) {
      _cancelResume();
      _resetTransport();
      if (_call?.ended == false) _call = _call!.end('disconnected');
      _emit();
    }
  }

  bool _matchesIncoming(CallSnapshot value, String id) =>
      value.id == id &&
      value.incoming &&
      value.phase == CallPhase.ringing &&
      value.deadline?.isAfter(DateTime.now()) == true;

  /// Restore only a matching ringing snapshot for a notification title.
  /// Background lookups do not publish a call or send commands.
  Future<CallSnapshot?> lookupIncoming(String id, Duration timeout) async {
    if (_disposed || _incomingLookup != null || timeout <= Duration.zero) {
      return null;
    }
    final known = _call;
    if (known != null && !known.ended) {
      return hasCurrentCallSnapshot && _matchesIncoming(known, id)
          ? known
          : null;
    }
    final lookup = (id: id, result: Completer<_LookedUpCall?>());
    _incomingLookup = lookup;
    reconnect();
    CallSnapshot? value;
    try {
      final matched = await lookup.result.future.timeout(
        timeout,
        onTimeout: () => null,
      );
      if (matched?.epoch == _epoch) value = matched?.call;
      return value != null && _matchesIncoming(value, id) ? value : null;
    } finally {
      _incomingLookup = null;
      if (!_disposed) {
        if (!_foreground && _notificationWakeCallId == null) {
          _resetTransport();
          _emit();
        } else if (value != null &&
            _status == SignalingStatus.ready &&
            !hasCurrentCallSnapshot &&
            _matchesIncoming(value, id)) {
          // Foreground or Decline can take over a lookup's authenticated socket.
          _snapshot(value);
        }
      }
    }
  }

  void reconnect() {
    if (_disposed ||
        (!_foreground &&
            _notificationWakeCallId == null &&
            _incomingLookup == null) ||
        _session == null ||
        _status != SignalingStatus.offline) {
      return;
    }
    if (!_session!.expiresAt.isAfter(DateTime.now())) {
      setSession(null);
      return;
    }
    _retry?.cancel();
    final epoch = ++_epoch;
    final token = _session!.token;
    _status = SignalingStatus.connecting;
    _message = null;
    _emit();
    unawaited(_open(token, epoch));
  }

  Future<void> _open(String token, int epoch) async {
    try {
      final connection = await connect(token);
      if (_disposed || epoch != _epoch) {
        await _close(connection);
        return;
      }
      _connection = connection;
      _deadline = Timer(commandTimeout, () => _transportLost('timeout'));
      _subscription = connection.events.listen(
        (event) {
          if (!_disposed && epoch == _epoch) _event(event);
        },
        onError: (Object _) {
          if (!_disposed && epoch == _epoch) _transportLost('disconnected');
        },
        onDone: () {
          if (!_disposed && epoch == _epoch) _transportLost('disconnected');
        },
      );
    } catch (error) {
      if (_disposed || epoch != _epoch) return;
      debugPrint(
        'ConnectCalls signaling open failed: ${switch (error) {
          SignalingFailure(code: 'unauthorized') => 'unauthorized',
          SignalingFailure(code: 'timeout') => 'timeout',
          _ => 'unavailable',
        }}',
      );
      if (error is SignalingFailure && error.code == 'unauthorized') {
        _lost('unavailable');
      } else {
        _transportLost('unavailable');
      }
    }
  }

  void _event(SignalEvent event) {
    if (_status == SignalingStatus.connecting) {
      if (event.type != 'ready') {
        _lost('unavailable');
        return;
      }
      _deadline?.cancel();
      _status = SignalingStatus.ready;
      debugPrint('ConnectCalls signaling ready');
      if (_restoring) {
        _deadline = Timer(
          const Duration(seconds: 2),
          () => _transportLost('timeout'),
        );
      }
      _emit();
      return;
    }
    switch (event.type) {
      case 'ready':
        _lost('unavailable');
      case 'call':
        _snapshot(event.call!);
      case 'ack':
        if (event.requestId != _pendingId) return;
        if ({'reject', 'cancel', 'hangup'}.contains(_pendingType) &&
            _call?.ended != true) {
          _lost('unavailable');
          return;
        }
        if (_pendingType == 'invite' && _call?.id != event.callId) {
          _lost('unavailable');
          return;
        }
        _clearPending();
        _emit();
      case 'error':
        if (event.requestId != _pendingId) return;
        if ({'reject', 'cancel', 'hangup'}.contains(_pendingType)) {
          _lost('disconnected', checkSession: false);
          return;
        }
        final incomingWon =
            _pendingType == 'invite' &&
            _call?.incoming == true &&
            _call?.ended == false;
        _message = incomingWon ? null : _errorText(event.error!);
        if (_pendingType == 'invite' && _call?.phase == CallPhase.inviting) {
          final peer = event.busyPeer;
          _call = _call!.end(
            event.error!,
            resolvedUsername: peer?.cidn == _call!.peerCidn
                ? peer?.username
                : null,
          );
        } else if (event.error == 'not_found' && _call?.id == _pendingCallId) {
          _call = _call?.end('disconnected');
        }
        _clearPending();
        _emit();
    }
  }

  void _snapshot(CallSnapshot value) {
    if (!_foreground &&
        _notificationWakeCallId != null &&
        value.id != _notificationWakeCallId) {
      return;
    }
    if (value.peerCidn == _session?.profile.cidn) {
      _lost('unavailable');
      return;
    }
    final lookup = _incomingLookup;
    if (lookup != null && value.id == lookup.id && !lookup.result.isCompleted) {
      lookup.result.complete(
        _matchesIncoming(value, lookup.id)
            ? (call: value, epoch: _epoch)
            : null,
      );
    }
    if (!_foreground && _notificationWakeCallId == null && lookup != null) {
      return;
    }
    final previous = _call;
    if (previous?.id == value.id) {
      if (value.version <= previous!.version) return;
      final disconnectedSnapshot =
          !hasCurrentCallSnapshot &&
          previous.ended &&
          previous.reason == 'disconnected';
      final pendingWake =
          disconnectedSnapshot &&
          previous.incoming &&
          value.phase == CallPhase.ringing;
      final terminalUpdate = disconnectedSnapshot && value.ended;
      if (previous.peerCidn != value.peerCidn ||
          previous.incoming != value.incoming ||
          (!pendingWake && value.phase.index < previous.phase.index) ||
          (previous.ended && !pendingWake && !terminalUpdate)) {
        _lost('unavailable');
        return;
      }
    } else {
      // Repeated terminal replies for an old call cannot overwrite a new call.
      if (value.ended) return;
      if (value.phase != CallPhase.ringing ||
          (previous != null &&
              !previous.ended &&
              previous.phase != CallPhase.inviting)) {
        _lost('unavailable');
        return;
      }
      // Simultaneous cross-invites can make this device the callee instead.
      if (previous?.phase == CallPhase.inviting &&
          !value.incoming &&
          previous!.peerCidn != value.peerCidn) {
        _lost('unavailable');
        return;
      }
    }
    if (previous?.id != value.id) _ending = false;
    if (previous?.phase != value.phase) {
      debugPrint(
        'ConnectCalls call phase: ${value.phase.name}, incoming=${value.incoming}, reason=${value.reason ?? 'none'}',
      );
    }
    _call = value;
    _callSnapshotEpoch = _epoch;
    if (_restoring) _cancelResume();
    _message = null;
    if (value.ended) _clearPending();
    _emit();
  }

  void invite(String cidn) {
    if (_disposed) return;
    final error = cidnError(cidn);
    if (error != null || cidn == _session?.profile.cidn) {
      _message = error ?? 'You can’t call yourself. Enter someone else’s CIDN.';
      _emit();
      return;
    }
    if (_status != SignalingStatus.ready) {
      _message = 'Calling is unavailable. Connect and try again.';
      _emit();
      return;
    }
    if (busy || (_call != null && !_call!.ended)) return;
    _ending = false;
    _call = CallSnapshot(
      version: 0,
      phase: CallPhase.inviting,
      incoming: false,
      peerCidn: cidn,
      peerUsername: '',
    );
    _send('invite', {'to_cidn': cidn});
  }

  void accept() {
    final current = _call;
    if (_ending ||
        current == null ||
        !current.incoming ||
        current.phase != CallPhase.ringing) {
      return;
    }
    _send('accept', {'call_id': current.id!});
  }

  void end() {
    final current = _call;
    if (current == null || current.ended || _ending) return;
    _ending = true;
    if (_restoring ||
        busy ||
        _status != SignalingStatus.ready ||
        current.phase == CallPhase.inviting) {
      // Unknown command outcomes are terminal. Never retry a mutation or keep
      // capture running while waiting for connectivity to return.
      _lost(
        current.phase == CallPhase.inviting ? 'cancelled' : 'hangup',
        checkSession: false,
      );
      return;
    }
    final action =
        (current.phase == CallPhase.accepted ||
            current.phase == CallPhase.connected)
        ? 'hangup'
        : current.incoming
        ? 'reject'
        : 'cancel';
    _send(action, {'call_id': current.id!});
  }

  void showMessage(String message) {
    _message = message;
    _emit();
  }

  void abortAudio(String message) {
    _lost('disconnected');
    _message = message;
    _emit();
  }

  void clearMessage() {
    _message = null;
    _emit();
  }

  void dismiss() {
    if (_call?.ended != true) return;
    _call = null;
    _message = null;
    _emit();
  }

  void _send(String type, Map<String, String> fields) {
    if (_disposed ||
        busy ||
        _status != SignalingStatus.ready ||
        _connection == null) {
      return;
    }
    if (_session?.expiresAt.isAfter(DateTime.now()) != true) {
      setSession(null);
      return;
    }
    _pendingId = _requestId();
    _pendingType = type;
    _pendingCallId = fields['call_id'];
    _message = null;
    _deadline?.cancel();
    _deadline = Timer(commandTimeout, () => _lost('timeout'));
    try {
      _connection!.send({'type': type, 'request_id': _pendingId!, ...fields});
      _emit();
    } catch (_) {
      _lost('disconnected');
    }
  }

  void _clearPending() {
    _pendingId = null;
    _pendingType = null;
    _pendingCallId = null;
    _deadline?.cancel();
    _deadline = null;
  }

  void _resetTransport() {
    _epoch++;
    _callSnapshotEpoch = null;
    _clearPending();
    final subscription = _subscription;
    _subscription = null;
    if (subscription != null) unawaited(subscription.cancel());
    final connection = _connection;
    _connection = null;
    if (connection != null) unawaited(_close(connection));
    _status = SignalingStatus.offline;
  }

  Future<void> _close(SignalConnection connection) async {
    try {
      await connection.close();
    } catch (_) {
      /* Best effort on teardown. */
    }
  }

  void _cancelResume() {
    _restoring = false;
    _retry?.cancel();
    _retry = null;
    _resumeDeadline?.cancel();
    _resumeDeadline = null;
    _deadline?.cancel();
  }

  void _transportLost(String reason) {
    debugPrint(
      'ConnectCalls signaling lost: $reason, phase=${_call?.phase.name ?? 'idle'}',
    );
    final resumable =
        !_disposed &&
        _foreground &&
        !busy &&
        _session?.expiresAt.isAfter(DateTime.now()) == true &&
        _call?.phase == CallPhase.connected;
    if (!_restoring && !resumable) {
      _lost(reason);
      return;
    }
    if (!_restoring) {
      _restoring = true;
      _resumeAttempts = 0;
      _resumeDeadline = Timer(resumeTimeout, () => _lost('disconnected'));
    }
    _resetTransport();
    if (_resumeAttempts >= 3) {
      _lost('disconnected');
      return;
    }
    _resumeAttempts++;
    _message = 'Reconnecting call…';
    _retry?.cancel();
    _retry = Timer(retryDelay * _resumeAttempts, reconnect);
    _emit();
    onSessionCheck?.call();
  }

  void _lost(String reason, {bool checkSession = true}) {
    final lookup = _incomingLookup;
    if (lookup != null && !lookup.result.isCompleted) {
      lookup.result.complete(null);
    }
    _cancelResume();
    _resetTransport();
    if (_call != null && !_call!.ended) _call = _call!.end(reason);
    _message = {'cancelled', 'hangup'}.contains(reason)
        ? null
        : reason == 'timeout'
        ? 'Could not confirm the call. Reconnect before trying again.'
        : 'Calling is unavailable. Connect and try again.';
    _emit();
    if (checkSession && !_disposed && _session != null) onSessionCheck?.call();
  }

  @override
  void dispose() {
    _disposed = true;
    final lookup = _incomingLookup;
    if (lookup != null && !lookup.result.isCompleted) {
      lookup.result.complete(null);
    }
    _cancelResume();
    _resetTransport();
    _session = null;
    _call = null;
    super.dispose();
  }
}

String _requestId() {
  final random = Random.secure();
  final bytes = List.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

String _errorText(String error) => switch (error) {
  'busy' => 'That person is already in a call.',
  'unavailable' =>
    'That person is unavailable. Check their connection and try again.',
  'rate_limited' => 'Too many call attempts. Please wait a minute.',
  'conflict' => 'The call has changed. Check its current state.',
  'not_found' => 'This call is no longer available.',
  _ => 'The call could not be started. Check the CIDN and try again.',
};
