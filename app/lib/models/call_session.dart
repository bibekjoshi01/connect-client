import 'package:flutter/foundation.dart';

import 'call_log.dart';
import 'cidn.dart';

enum CallPhase {
  idle,
  dialing,
  ringing,
  incoming,
  connecting,
  active,
  onHold,
  reconnecting,
  ended,
}

enum CallEndReason {
  hungUp,
  remoteHungUp,
  declined,
  busy,
  noAnswer,
  unreachable,
  notConnected,
  failed,
}

enum AudioRoute { earpiece, speaker, bluetooth, wiredHeadset }

enum CallQuality { good, fair, poor }

/// The single integration seam between the UI and a calling engine.
///
/// A driver receives the user's intents and reports what actually happens
/// back through the `report*` methods of the [CallSession] it is bound to.
abstract interface class CallDriver {
  void bind(CallSession session);
  void dial(String cidn);
  void accept();
  void decline();
  void hangUp();
  void setMuted(bool muted);
  void setOnHold(bool onHold);
  void setAudioRoute(AudioRoute route);
  void sendDigit(String digit);
  void dispose();
}

final _digitPattern = RegExp(r'^[0-9*#]$');

/// State of the one call the app can have at a time.
class CallSession extends ChangeNotifier {
  CallSession({
    required CallDriver driver,
    this._clock = DateTime.now,
    this._onCallEnded,
  }) : _driver = driver {
    driver.bind(this);
  }

  final DateTime Function() _clock;
  final void Function(CallLogEntry entry)? _onCallEnded;
  CallDriver _driver;
  CallDriver? _pendingDriver;
  int _nextLogId = 1000;

  CallPhase _phase = CallPhase.idle;
  CallEndReason? _endReason;
  String? _peerCidn;
  CallDirection? _direction;
  DateTime? _startedAt;
  DateTime? _connectedAt;
  DateTime? _endedAt;
  bool _muted = false;
  AudioRoute _audioRoute = AudioRoute.earpiece;
  List<AudioRoute> _availableRoutes = const [AudioRoute.earpiece];
  CallQuality _quality = CallQuality.good;

  CallDriver get driver => _driver;
  CallPhase get phase => _phase;
  CallEndReason? get endReason => _endReason;
  String? get peerCidn => _peerCidn;
  CallDirection? get direction => _direction;
  DateTime? get connectedAt => _connectedAt;
  bool get muted => _muted;
  AudioRoute get audioRoute => _audioRoute;
  List<AudioRoute> get availableRoutes => _availableRoutes;
  CallQuality get quality => _quality;
  bool get inCall => _phase != CallPhase.idle && _phase != CallPhase.ended;

  Duration get elapsed {
    final connected = _connectedAt;
    if (connected == null) return Duration.zero;
    return (_endedAt ?? _clock()).difference(connected);
  }

  void start(String cidn) {
    if (!isValidCidn(cidn)) {
      throw ArgumentError.value(cidn, 'cidn', 'must be 10 digits');
    }
    if (inCall) throw StateError('A call is already in progress');
    _begin(cidn, CallDirection.outgoing, CallPhase.dialing);
    _driver.dial(cidn);
  }

  void accept() {
    if (_phase != CallPhase.incoming) return;
    _driver.accept();
  }

  void decline() {
    if (_phase != CallPhase.incoming) return;
    _driver.decline();
    reportPhase(CallPhase.ended, reason: CallEndReason.declined);
  }

  void end() {
    if (!inCall) return;
    if (_phase == CallPhase.incoming) return decline();
    _driver.hangUp();
    reportPhase(CallPhase.ended, reason: CallEndReason.hungUp);
  }

  void toggleMute() {
    if (!inCall) return;
    _muted = !_muted;
    _driver.setMuted(_muted);
    notifyListeners();
  }

  void toggleHold() {
    if (_phase == CallPhase.active) {
      _driver.setOnHold(true);
      _setPhase(CallPhase.onHold);
    } else if (_phase == CallPhase.onHold) {
      _driver.setOnHold(false);
      _setPhase(CallPhase.active);
    }
  }

  void setAudioRoute(AudioRoute route) {
    if (!_availableRoutes.contains(route)) {
      throw ArgumentError.value(route, 'route', 'is not available');
    }
    _audioRoute = route;
    _driver.setAudioRoute(route);
    notifyListeners();
  }

  void sendDigit(String digit) {
    if (!_digitPattern.hasMatch(digit)) {
      throw ArgumentError.value(digit, 'digit', 'must be 0-9, * or #');
    }
    if (_phase != CallPhase.active) {
      throw StateError('Digits can only be sent during an active call');
    }
    _driver.sendDigit(digit);
  }

  /// Clears an ended call so the next one can start.
  void reset() {
    if (inCall) return;
    _phase = CallPhase.idle;
    _endReason = null;
    _peerCidn = null;
    _direction = null;
    _startedAt = null;
    _connectedAt = null;
    _endedAt = null;
    _muted = false;
    _quality = CallQuality.good;
    notifyListeners();
  }

  /// Swaps the driver now when idle, otherwise once the current call ends.
  void replaceDriver(CallDriver next) {
    if (inCall) {
      _pendingDriver = next;
      return;
    }
    _swapDriver(next);
  }

  void reportIncoming(String cidn) {
    if (inCall || !isValidCidn(cidn)) return;
    _begin(cidn, CallDirection.incoming, CallPhase.incoming);
  }

  void reportPhase(CallPhase phase, {CallEndReason? reason}) {
    if (!inCall || phase == CallPhase.idle) return;
    if (phase == CallPhase.ended) {
      _finish(reason ?? CallEndReason.failed);
      return;
    }
    if ((phase == CallPhase.active || phase == CallPhase.onHold) &&
        _connectedAt == null) {
      _connectedAt = _clock();
    }
    _setPhase(phase);
  }

  void reportQuality(CallQuality quality) {
    _quality = quality;
    notifyListeners();
  }

  void reportRoutes(List<AudioRoute> available, AudioRoute current) {
    _availableRoutes = List.unmodifiable(available);
    _audioRoute = current;
    notifyListeners();
  }

  @override
  void dispose() {
    _driver.dispose();
    _pendingDriver?.dispose();
    super.dispose();
  }

  void _begin(String cidn, CallDirection direction, CallPhase phase) {
    _peerCidn = cidn;
    _direction = direction;
    _startedAt = _clock();
    _connectedAt = null;
    _endedAt = null;
    _endReason = null;
    _muted = false;
    _quality = CallQuality.good;
    _setPhase(phase);
  }

  void _setPhase(CallPhase phase) {
    _phase = phase;
    notifyListeners();
  }

  void _finish(CallEndReason reason) {
    _endReason = reason;
    _endedAt = _clock();
    _phase = CallPhase.ended;
    _onCallEnded?.call(
      CallLogEntry(
        id: _nextLogId++,
        cidn: _peerCidn!,
        direction: _direction!,
        outcome: _outcomeFor(reason),
        startedAt: _startedAt!,
        duration: elapsed,
      ),
    );
    final pending = _pendingDriver;
    if (pending != null) {
      _pendingDriver = null;
      _swapDriver(pending);
    }
    notifyListeners();
  }

  CallOutcome _outcomeFor(CallEndReason reason) {
    if (_connectedAt != null) return CallOutcome.answered;
    if (_direction == CallDirection.incoming) {
      return reason == CallEndReason.declined
          ? CallOutcome.declined
          : CallOutcome.missed;
    }
    return switch (reason) {
      CallEndReason.busy => CallOutcome.busy,
      CallEndReason.noAnswer => CallOutcome.noAnswer,
      CallEndReason.notConnected => CallOutcome.notConnected,
      _ => CallOutcome.failed,
    };
  }

  void _swapDriver(CallDriver next) {
    if (identical(next, _driver)) return;
    _driver.dispose();
    _driver = next;
    next.bind(this);
  }
}
