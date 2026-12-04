import 'package:connect_mobile/models/call_drivers.dart';
import 'package:connect_mobile/models/call_log.dart';
import 'package:connect_mobile/models/call_session.dart';
import 'package:flutter_test/flutter_test.dart';

const peer = '4445556667';
const caller = '1112223334';

void main() {
  late DateTime now;
  late List<CallLogEntry> logged;

  CallSession demoSession() => CallSession(
    driver: DemoCallDriver(incomingCidn: caller),
    clock: () => now,
    onCallEnded: logged.add,
  );

  setUp(() {
    now = DateTime(2026, 12, 3, 10);
    logged = [];
  });

  testWidgets('demo outgoing call lifecycle and log entry', (tester) async {
    final s = demoSession();
    s.start(peer);
    expect(s.phase, CallPhase.dialing);
    expect(s.direction, CallDirection.outgoing);
    expect(s.peerCidn, peer);
    expect(s.inCall, isTrue);
    await tester.pump(const Duration(seconds: 1));
    expect(s.phase, CallPhase.ringing);
    await tester.pump(const Duration(seconds: 2));
    expect(s.phase, CallPhase.active);
    expect(s.availableRoutes, [
      AudioRoute.earpiece,
      AudioRoute.speaker,
      AudioRoute.bluetooth,
    ]);
    expect(s.quality, CallQuality.good);
    now = now.add(const Duration(seconds: 65));
    expect(s.elapsed, const Duration(seconds: 65));
    s.end();
    expect(s.phase, CallPhase.ended);
    expect(s.endReason, CallEndReason.hungUp);
    expect(s.inCall, isFalse);
    now = now.add(const Duration(seconds: 30));
    expect(s.elapsed, const Duration(seconds: 65), reason: 'frozen at end');
    expect(logged, hasLength(1));
    expect(logged.single.outcome, CallOutcome.answered);
    expect(logged.single.duration, const Duration(seconds: 65));
    expect(logged.single.cidn, peer);
    expect(logged.single.startedAt, DateTime(2026, 12, 3, 10));
    s.reset();
    expect(s.phase, CallPhase.idle);
    expect(s.peerCidn, isNull);
  });

  testWidgets('start validates input and refuses a second call', (
    tester,
  ) async {
    final s = demoSession();
    expect(() => s.start('123'), throwsArgumentError);
    s.start(peer);
    expect(() => s.start(caller), throwsStateError);
    expect(s.peerCidn, peer);
    s.end();
  });

  testWidgets('incoming declined is logged as declined', (tester) async {
    final s = demoSession();
    (s.driver as DemoCallDriver).simulate(DemoScenario.incomingCall);
    expect(s.phase, CallPhase.incoming);
    expect(s.direction, CallDirection.incoming);
    expect(s.peerCidn, caller);
    s.decline();
    expect(s.endReason, CallEndReason.declined);
    expect(logged.single.outcome, CallOutcome.declined);
  });

  testWidgets('unanswered incoming remote hang-up is logged as missed', (
    tester,
  ) async {
    final s = demoSession();
    final driver = s.driver as DemoCallDriver;
    driver.simulate(DemoScenario.incomingCall);
    driver.simulate(DemoScenario.remoteHangUp);
    expect(s.endReason, CallEndReason.remoteHungUp);
    expect(logged.single.outcome, CallOutcome.missed);
    expect(logged.single.direction, CallDirection.incoming);
  });

  testWidgets('accepted incoming call becomes active', (tester) async {
    final s = demoSession();
    (s.driver as DemoCallDriver).simulate(DemoScenario.incomingCall);
    s.accept();
    expect(s.phase, CallPhase.active);
    expect(s.connectedAt, now);
    s.end();
    expect(logged.single.outcome, CallOutcome.answered);
  });

  testWidgets('busy scenario ends with busy outcome', (tester) async {
    final s = demoSession();
    s.start(peer);
    (s.driver as DemoCallDriver).simulate(DemoScenario.busy);
    expect(s.phase, CallPhase.ended);
    expect(s.endReason, CallEndReason.busy);
    expect(logged.single.outcome, CallOutcome.busy);
    await tester.pump(const Duration(seconds: 5));
    expect(s.phase, CallPhase.ended, reason: 'stale timers are cancelled');
    expect(logged, hasLength(1));
  });

  testWidgets('no answer scenario ends with noAnswer outcome', (tester) async {
    final s = demoSession();
    s.start(peer);
    await tester.pump(const Duration(seconds: 1));
    (s.driver as DemoCallDriver).simulate(DemoScenario.noAnswer);
    expect(logged.single.outcome, CallOutcome.noAnswer);
  });

  testWidgets('reconnecting returns to active and quality can drop', (
    tester,
  ) async {
    final s = demoSession();
    s.start(peer);
    await tester.pump(const Duration(seconds: 3));
    final driver = s.driver as DemoCallDriver;
    driver.simulate(DemoScenario.reconnecting);
    expect(s.phase, CallPhase.reconnecting);
    await tester.pump(const Duration(seconds: 3));
    expect(s.phase, CallPhase.active);
    driver.simulate(DemoScenario.poorConnection);
    expect(s.quality, CallQuality.poor);
    s.end();
  });

  testWidgets('hold, mute, audio route and digits', (tester) async {
    final s = demoSession();
    s.start(peer);
    expect(() => s.sendDigit('5'), throwsStateError, reason: 'not active');
    await tester.pump(const Duration(seconds: 3));
    s.toggleMute();
    expect(s.muted, isTrue);
    s.toggleHold();
    expect(s.phase, CallPhase.onHold);
    s.toggleHold();
    expect(s.phase, CallPhase.active);
    s.setAudioRoute(AudioRoute.speaker);
    expect(s.audioRoute, AudioRoute.speaker);
    expect(() => s.setAudioRoute(AudioRoute.wiredHeadset), throwsArgumentError);
    s.sendDigit('5');
    s.sendDigit('#');
    expect(() => s.sendDigit('x'), throwsArgumentError);
    s.end();
  });

  testWidgets('offline driver ends notConnected', (tester) async {
    final s = CallSession(
      driver: OfflineCallDriver(),
      clock: () => now,
      onCallEnded: logged.add,
    );
    s.start(peer);
    await tester.pump();
    expect(s.phase, CallPhase.ended);
    expect(s.endReason, CallEndReason.notConnected);
    expect(logged.single.outcome, CallOutcome.notConnected);
  });

  testWidgets('replaceDriver defers during a call', (tester) async {
    final s = demoSession();
    final offline = OfflineCallDriver();
    s.start(peer);
    s.replaceDriver(offline);
    expect(s.driver, isA<DemoCallDriver>());
    s.end();
    expect(s.driver, same(offline));
    s.reset();
    s.replaceDriver(DemoCallDriver(incomingCidn: caller));
    expect(s.driver, isA<DemoCallDriver>(), reason: 'immediate when idle');
  });

  testWidgets('listeners are notified on phase changes', (tester) async {
    final s = demoSession();
    var notified = 0;
    s.addListener(() => notified++);
    s.start(peer);
    await tester.pump(const Duration(seconds: 3));
    s.end();
    expect(notified, greaterThanOrEqualTo(4));
  });
}
