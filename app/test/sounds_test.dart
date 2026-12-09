import 'package:connect_mobile/calling/call_platform.dart';
import 'package:connect_mobile/calling/call_controller.dart';
import 'package:connect_mobile/calling/signaling_models.dart';
import 'package:connect_mobile/screens/new_call_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'call_fakes.dart';
import 'auth_fakes.dart';
import 'voice_fakes.dart';

void main() {
  const channel = MethodChannel('connect/call_system');

  testWidgets(
    'keypad sounds only accompany entered digits and never block input',
    (tester) async {
      final digits = <String>[];
      var broken = false;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        if (call.method == 'keypad') {
          digits.add((call.arguments as Map)['digit'] as String);
          if (broken) throw PlatformException(code: 'unavailable');
        }
        return null;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      await tester.pumpWidget(MaterialApp(home: NewCallScreen(onDial: (_) {})));
      for (final digit in '0123456789'.split('')) {
        broken = digit == '5';
        await tester.tap(find.byKey(ValueKey('dial-$digit')));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.byKey(const ValueKey('dial-9')));
      await tester.pumpAndSettle();
      expect(digits, '0123456789'.split(''));
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('call-id-display'))).data,
        '012-345-6789',
      );
      await tester.longPress(find.byKey(const ValueKey('delete-call-id')));
      await tester.pumpAndSettle();
      expect(digits, hasLength(10));
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'native sound snapshots include pending calls, confirmed ringing and exact end reason',
    (tester) async {
      final sent = <Map<dynamic, dynamic>>[];
      var resets = 0;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        if (call.method == 'soundState') sent.add(call.arguments as Map);
        if (call.method == 'clearSounds') resets++;
        return null;
      });
      final socket = FakeSignalConnection();
      final calls = CallController(connect: (_) async => socket);
      final voice = fixtureVoice(calls, () => testSession());
      final platform = CallPlatform(channel: channel, enabled: true)
        ..bind(calls, voice);
      calls.setSession(testSession());
      await tester.pump();
      socket.event(const SignalEvent(type: 'ready'));
      calls.invite(peerCidn);
      platform.update();
      await tester.pump();
      expect(sent.last['phase'], 'inviting');
      expect(sent.last['key'], startsWith('pending-'));
      socket.event(SignalEvent(type: 'call', call: callSnapshot()));
      platform.update();
      await tester.pump();
      expect(sent.last['alerted'], isFalse);
      socket.event(
        SignalEvent(
          type: 'call',
          call: CallSnapshot(
            id: signalCallId,
            version: 2,
            phase: CallPhase.ringing,
            incoming: false,
            peerCidn: peerCidn,
            peerUsername: 'bob',
            alerted: true,
            deadline: DateTime.now().add(const Duration(seconds: 30)),
          ),
        ),
      );
      platform.update();
      await tester.pump();
      expect(sent.last['alerted'], isTrue);
      expect(sent.last['audio_active'], isFalse);
      final count = sent.length;
      platform.update();
      await tester.pump();
      expect(sent, hasLength(count));
      socket.event(
        SignalEvent(
          type: 'call',
          call: callSnapshot(
            phase: CallPhase.ended,
            version: 3,
            reason: 'no_answer',
          ),
        ),
      );
      platform.update();
      await tester.pump();
      expect(sent.last['reason'], 'no_answer');
      calls.dismiss();
      platform.update();
      await tester.pump();
      expect(sent.last, {'phase': 'idle'});
      platform.dispose();
      voice.dispose();
      calls.dispose();
      await tester.pump();
      expect(resets, 1);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      );
    },
  );
}
