import 'dart:async';

import 'package:connect_mobile/calling/call_platform.dart';
import 'package:connect_mobile/calling/call_controller.dart';
import 'package:connect_mobile/calling/signaling_models.dart';
import 'package:connect_mobile/screens/call_screen.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'auth_fakes.dart';
import 'call_fakes.dart';
import 'voice_fakes.dart';

class PushApi extends FakeAuthApi {
  final registrations = <String>[];
  @override
  Future<void> registerPush(String token, String address) async {
    registrations.add(address);
  }
}

void main() {
  const channel = MethodChannel('connect/call_system');
  test('call duration formatting preserves long calls', () {
    expect(formatCallDuration(Duration.zero), '00:00');
    expect(formatCallDuration(const Duration(seconds: 65)), '01:05');
    expect(formatCallDuration(const Duration(hours: 2, seconds: 1)), '120:01');
  });

  for (final matching in [false, true]) {
    testWidgets(
      'notification answer requires a matching live invite: $matching',
      (tester) async {
        final socket = FakeSignalConnection();
        final calls = CallController(connect: (_) async => socket);
        final audio = FakeAudioDevice();
        final voice = fixtureVoice(calls, () => testSession(), audio: audio);
        var action = <String, dynamic>{
          'call_id': matching
              ? signalCallId
              : 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
          'action': 'answer',
        };
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          (call) async {
            if (call.method == 'action') {
              final value = action;
              action = {};
              return value.isEmpty ? null : value;
            }
            return null;
          },
        );
        final platform = CallPlatform(channel: channel, enabled: true)
          ..bind(calls, voice);
        platform.setForeground(false);
        calls.setSession(testSession());
        await tester.pump();
        socket.event(const SignalEvent(type: 'ready'));
        socket.event(
          SignalEvent(type: 'call', call: callSnapshot(incoming: true)),
        );
        platform.update();
        await tester.pump();
        expect(socket.commands, isEmpty);
        expect(audio.starts, 0);
        platform.setForeground(true);
        await tester.pump();
        expect(
          socket.commands.map((e) => e['type']).toList(),
          matching ? ['accept'] : <String>[],
        );
        platform.update();
        await tester.pump();
        expect(socket.commands.length, matching ? 1 : 0);
        // A notification never fabricates acceptance or starts audio.
        expect(calls.call?.phase, CallPhase.ringing);
        expect(audio.starts, 0);
        platform.dispose();
        voice.dispose();
        calls.dispose();
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        );
        await tester.pump();
      },
    );
  }

  testWidgets(
    'verified idle cancels stale push hints once without inventing a call',
    (tester) async {
      final commands = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        commands.add(call.method);
        return null;
      });
      final socket = FakeSignalConnection();
      final calls = CallController(connect: (_) async => socket);
      final voice = fixtureVoice(calls, () => testSession());
      final platform = CallPlatform(channel: channel, enabled: true)
        ..bind(calls, voice);
      calls.setSession(testSession());
      await tester.pump();
      platform.update();
      await tester.pump();
      expect(commands.where((c) => c == 'verifiedIdle'), isEmpty);
      socket.event(const SignalEvent(type: 'ready'));
      platform.update();
      platform.update();
      await tester.pump();
      expect(commands.where((c) => c == 'verifiedIdle').length, 1);
      expect(commands.where((c) => c == 'update'), isEmpty);
      platform.dispose();
      voice.dispose();
      calls.dispose();
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      );
      await tester.pump();
    },
  );

  testWidgets(
    'logout ends Android presentation and cancels in-flight token lookup',
    (tester) async {
      final pending = Completer<String?>();
      final updates = <Map<dynamic, dynamic>>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        if (call.method == 'pushToken') return pending.future;
        if (call.method == 'update') updates.add(call.arguments as Map);
        return null;
      });
      final api = PushApi();
      final socket = FakeSignalConnection();
      final calls = CallController(connect: (_) async => socket);
      final voice = fixtureVoice(calls, () => testSession());
      final platform = CallPlatform(channel: channel, enabled: true)
        ..bind(calls, voice);
      calls.setSession(testSession());
      await tester.pump();
      socket.event(const SignalEvent(type: 'ready'));
      socket.event(
        SignalEvent(type: 'call', call: callSnapshot(incoming: true)),
      );
      platform.update();
      final syncing = platform.session(testSession(), api);
      await tester.pump();
      calls.setSession(null);
      platform.update();
      await platform.session(null, api);
      await syncing;
      pending.complete('synthetic-old-device-registration');
      await tester.pump();
      expect(api.registrations, isEmpty);
      expect(updates.last, {'call_id': signalCallId, 'state': 'ended'});
      platform.dispose();
      voice.dispose();
      calls.dispose();
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      );
      await tester.pump();
    },
  );

  testWidgets(
    'push registration is coalesced and token refresh synchronizes again',
    (tester) async {
      final api = PushApi();
      final pending = Completer<String?>();
      var lookups = 0;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        if (call.method == 'pushToken') {
          lookups++;
          return lookups == 1
              ? pending.future
              : 'synthetic-refreshed-registration';
        }
        return null;
      });
      final calls = offlineCalls();
      final voice = fixtureVoice(calls, () => testSession());
      final platform = CallPlatform(channel: channel, enabled: true)
        ..bind(calls, voice);
      final first = platform.session(testSession(), api);
      await platform.session(testSession(), api);
      await tester.pump();
      expect(lookups, 1);
      pending.complete('synthetic-first-registration');
      await first;
      expect(api.registrations, ['synthetic-first-registration']);
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('pushTokenChanged'),
        ),
        (_) {},
      );
      await tester.pump();
      expect(api.registrations, [
        'synthetic-first-registration',
        'synthetic-refreshed-registration',
      ]);
      platform.dispose();
      voice.dispose();
      calls.dispose();
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      );
      await tester.pump();
    },
  );
}
