import 'dart:async';

import 'call_session.dart';
import 'sample_data.dart';

/// Situations the demo driver can act out on request.
enum DemoScenario {
  incomingCall,
  busy,
  noAnswer,
  reconnecting,
  poorConnection,
  remoteHangUp,
}

/// Scripted, clearly fake calls for exploring the UI before real calling
/// exists. No network or audio is used.
class DemoCallDriver implements CallDriver {
  DemoCallDriver({
    required this.incomingCidn,
    this.ringAfter = const Duration(seconds: 1),
    this.answerAfter = const Duration(seconds: 2),
  });

  final String incomingCidn;
  final Duration ringAfter;
  final Duration answerAfter;
  static const reconnectAfter = Duration(seconds: 3);
  static const _routes = [
    AudioRoute.earpiece,
    AudioRoute.speaker,
    AudioRoute.bluetooth,
  ];

  CallSession? _session;
  final _timers = <Timer>[];

  @override
  void bind(CallSession session) => _session = session;

  @override
  void dial(String cidn) {
    final session = _session;
    if (session == null) return;
    session.reportRoutes(_routes, AudioRoute.earpiece);
    session.reportQuality(CallQuality.good);
    _after(ringAfter, () {
      if (session.phase != CallPhase.dialing) return;
      session.reportPhase(CallPhase.ringing);
      _after(answerAfter, () {
        if (session.phase == CallPhase.ringing) {
          session.reportPhase(CallPhase.active);
        }
      });
    });
  }

  /// Acts out [scenario] on the current call, or starts an incoming call.
  void simulate(DemoScenario scenario) {
    final session = _session;
    if (session == null) return;
    final phase = session.phase;
    final ringingOut = phase == CallPhase.dialing || phase == CallPhase.ringing;
    switch (scenario) {
      case DemoScenario.incomingCall:
        if (session.inCall) return;
        session.reportRoutes(_routes, AudioRoute.earpiece);
        session.reportIncoming(incomingCidn);
      case DemoScenario.busy:
        if (!ringingOut) return;
        _end(CallEndReason.busy);
      case DemoScenario.noAnswer:
        if (!ringingOut) return;
        _end(CallEndReason.noAnswer);
      case DemoScenario.reconnecting:
        if (phase != CallPhase.active) return;
        session.reportPhase(CallPhase.reconnecting);
        _after(reconnectAfter, () {
          if (session.phase == CallPhase.reconnecting) {
            session.reportPhase(CallPhase.active);
          }
        });
      case DemoScenario.poorConnection:
        if (session.inCall) session.reportQuality(CallQuality.poor);
      case DemoScenario.remoteHangUp:
        if (session.inCall) _end(CallEndReason.remoteHungUp);
    }
  }

  @override
  void accept() => _session?.reportPhase(CallPhase.active);

  @override
  void decline() => _cancelTimers();

  @override
  void hangUp() => _cancelTimers();

  @override
  void setMuted(bool muted) {}

  @override
  void setOnHold(bool onHold) {}

  @override
  void setAudioRoute(AudioRoute route) {}

  @override
  void sendDigit(String digit) {}

  @override
  void dispose() {
    _cancelTimers();
    _session = null;
  }

  void _end(CallEndReason reason) {
    _cancelTimers();
    _session?.reportPhase(CallPhase.ended, reason: reason);
  }

  void _after(Duration delay, void Function() action) =>
      _timers.add(Timer(delay, action));

  void _cancelTimers() {
    for (final timer in _timers) {
      timer.cancel();
    }
    _timers.clear();
  }
}

/// Used when demo mode is off and no real engine exists yet: every call
/// ends immediately as not connected.
class OfflineCallDriver implements CallDriver {
  CallSession? _session;

  @override
  void bind(CallSession session) => _session = session;

  @override
  void dial(String cidn) {
    final session = _session;
    scheduleMicrotask(
      () => session?.reportPhase(
        CallPhase.ended,
        reason: CallEndReason.notConnected,
      ),
    );
  }

  @override
  void accept() {}

  @override
  void decline() {}

  @override
  void hangUp() {}

  @override
  void setMuted(bool muted) {}

  @override
  void setOnHold(bool onHold) {}

  @override
  void setAudioRoute(AudioRoute route) {}

  @override
  void sendDigit(String digit) {}

  @override
  void dispose() => _session = null;
}

/// The driver matching the demo-mode preference. Demo incoming calls come
/// from the first sample contact.
CallDriver driverForDemoMode(bool demo) => demo
    ? DemoCallDriver(incomingCidn: sampleContacts().first.cidn)
    : OfflineCallDriver();
