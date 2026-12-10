import 'dart:async';

import 'package:connect_mobile/calling/call_platform.dart';
import 'package:connect_mobile/auth/auth_api.dart';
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
  int failures = 0;
  Completer<void>? gate;
  @override
  Future<void> registerPush(String token, String address) async {
    registrations.add(address);
    if (failures > 0) {
      failures--;
      throw const AuthFailure('network');
    }
    await gate?.future;
  }
}

void main() {
  const channel = MethodChannel('connect/call_system');
  for (final savedName in ['Saved Contact', null]) {
    testWidgets(
      'background caller lookup uses the authenticated invite ($savedName)',
      (tester) async {
        final socket = FakeSignalConnection();
        final calls = CallController(connect: (_) async => socket)
          ..setForeground(false)
          ..setSession(testSession());
        final audio = FakeAudioDevice();
        final voice = fixtureVoice(calls, () => testSession(), audio: audio);
        final notifications = <MethodCall>[];
        final messenger = tester.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(channel, (call) async {
          notifications.add(call);
          if (call.method == 'incomingLookup') {
            return {
              'call_id': signalCallId,
              'until_ms': DateTime.now().millisecondsSinceEpoch + 1500,
            };
          }
          return null;
        });
        final platform = CallPlatform(channel: channel, enabled: true)
          ..setForeground(false)
          ..bind(calls, voice, contactName: (_) => savedName);
        calls.addListener(platform.update);
        addTearDown(() {
          calls.removeListener(platform.update);
          platform.dispose();
          voice.dispose();
          calls.dispose();
          messenger.setMockMethodCallHandler(channel, null);
        });
        Iterable<MethodCall> details() => notifications.where(
          (call) => call.method == 'incomingCallerDetails',
        );
        await tester.pump();
        socket.event(const SignalEvent(type: 'ready'));
        socket.event(
          SignalEvent(
            type: 'call',
            call: callSnapshot(
              incoming: true,
              id: 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
            ),
          ),
        );
        await tester.pump();
        expect(details(), isEmpty);
        socket.event(
          SignalEvent(type: 'call', call: callSnapshot(incoming: true)),
        );
        await tester.pump();
        expect(details().single.arguments, {
          'call_id': signalCallId,
          'display_name': savedName ?? 'bob',
          'cidn': peerCidn,
        });
        expect(notifications.where((call) => call.method == 'update'), isEmpty);
        expect(calls.call, isNull);
        expect(calls.status, SignalingStatus.offline);
        expect(socket.commands, isEmpty);
        expect(audio.starts, 0);
      },
    );
  }

  testWidgets('background Answer waits for the restored authenticated invite', (
    tester,
  ) async {
    final sockets = <FakeSignalConnection>[];
    final calls = CallController(
      connect: (_) async {
        final socket = FakeSignalConnection();
        sockets.add(socket);
        return socket;
      },
    );
    final audio = FakeAudioDevice();
    final voice = fixtureVoice(calls, () => testSession(), audio: audio);
    Map<String, dynamic>? queued;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      if (call.method == 'action') {
        final action = queued;
        queued = null;
        return action;
      }
      return null;
    });
    final platform = CallPlatform(channel: channel, enabled: true)
      ..bind(calls, voice);
    calls.addListener(platform.update);
    voice.addListener(platform.update);
    addTearDown(() {
      calls.removeListener(platform.update);
      voice.removeListener(platform.update);
      platform.dispose();
      voice.dispose();
      calls.dispose();
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      );
    });
    calls.setSession(testSession());
    await tester.pump();
    sockets.first.event(const SignalEvent(type: 'ready'));
    sockets.first.event(
      SignalEvent(type: 'call', call: callSnapshot(incoming: true)),
    );
    platform.setForeground(false);
    calls.setForeground(false);
    await tester.pump();
    expect(calls.call!.ended, isTrue);
    queued = {'call_id': signalCallId, 'action': 'answer'};
    // Native foreground/Answer arrives before the reconnect's call snapshot.
    platform.setForeground(true);
    await tester.pump();
    queued = {'call_id': signalCallId, 'action': 'open'};
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      channel.name,
      const StandardMethodCodec().encodeMethodCall(
        const MethodCall('actionAvailable'),
      ),
      (_) {},
    );
    await tester.pump();
    calls.setForeground(true);
    await tester.pump();
    final restored = sockets.last;
    restored.event(const SignalEvent(type: 'ready'));
    await tester.pump();
    expect(restored.commands, isEmpty);
    expect(audio.starts, 0);
    restored.event(
      SignalEvent(type: 'call', call: callSnapshot(incoming: true, version: 2)),
    );
    await tester.pump();
    expect(restored.commands.map((c) => c['type']), ['accept']);
    platform.update();
    await tester.pump();
    expect(restored.commands, hasLength(1));
    expect(audio.starts, 0); // Server acceptance is still required.
    restored.event(
      SignalEvent(
        type: 'ack',
        requestId: restored.commands.single['request_id'],
        callId: signalCallId,
      ),
    );
  });
  testWidgets('cold notification Decline rejects only the restored call', (
    tester,
  ) async {
    final socket = FakeSignalConnection();
    var opens = 0;
    final calls = CallController(
      connect: (_) async {
        opens++;
        return socket;
      },
    )..setForeground(false);
    final audio = FakeAudioDevice();
    final voice = fixtureVoice(calls, () => testSession(), audio: audio);
    final finished = <String>[];
    var queued = true;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      if (call.method == 'action' && queued) {
        queued = false;
        return {
          'call_id': signalCallId,
          'action': 'end',
          'wake_until_ms': '${DateTime.now().millisecondsSinceEpoch + 8000}',
        };
      }
      if (call.method == 'notificationEndFinished') {
        finished.add(call.arguments as String);
      }
      if (call.method == 'update') {
        expect((call.arguments as Map)['state'], 'ended');
      }
      return null;
    });
    final platform = CallPlatform(channel: channel, enabled: true)
      ..setForeground(false)
      ..bind(calls, voice);
    calls.addListener(platform.update);
    addTearDown(() {
      calls.removeListener(platform.update);
      platform.dispose();
      voice.dispose();
      calls.dispose();
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      );
    });

    await tester.pump();
    expect(opens, 0);
    expect(platform.notificationEndPending, isTrue);
    calls.setSession(testSession());
    await tester.pump();
    expect(opens, 1);
    socket.event(const SignalEvent(type: 'ready'));
    await tester.pump();
    expect(socket.commands, isEmpty);
    socket.event(
      SignalEvent(
        type: 'call',
        call: callSnapshot(
          incoming: true,
          id: 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
        ),
      ),
    );
    await tester.pump();
    expect(socket.commands, isEmpty);
    socket.event(SignalEvent(type: 'call', call: callSnapshot(incoming: true)));
    await tester.pump();
    expect(socket.commands.map((command) => command['type']), ['reject']);
    expect(audio.starts, 0);
    socket.event(
      SignalEvent(
        type: 'call',
        call: callSnapshot(
          incoming: true,
          version: 2,
          phase: CallPhase.ended,
          reason: 'rejected',
        ),
      ),
    );
    await tester.pump();
    expect(finished, [signalCallId]);
    expect(calls.status, SignalingStatus.offline);
    expect(socket.commands, hasLength(1));
  });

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
    'failed registration is visible and retries with bounded backoff',
    (tester) async {
      final api = PushApi()..failures = 1;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        if (call.method == 'pushToken') return 'synthetic-retry-address';
        return null;
      });
      final platform = CallPlatform(channel: channel, enabled: true);
      await platform.session(testSession(), api);
      expect(platform.registrationState, PushRegistrationState.failed);
      expect(platform.registrationError, 'network');
      await tester.pump(const Duration(seconds: 2));
      expect(api.registrations.length, 2);
      expect(platform.registrationState, PushRegistrationState.ready);
      platform.dispose();
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      );
      await tester.pump();
    },
  );

  testWidgets(
    'token rotation serializes writes so an older address cannot overwrite the new one',
    (tester) async {
      final api = PushApi()..gate = Completer<void>();
      var lookups = 0;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        if (call.method == 'pushToken') {
          return ++lookups == 1
              ? 'synthetic-older-address'
              : 'synthetic-newer-address';
        }
        return null;
      });
      final calls = offlineCalls();
      final voice = fixtureVoice(calls, () => testSession());
      final platform = CallPlatform(channel: channel, enabled: true)
        ..bind(calls, voice);
      final first = platform.session(testSession(), api);
      await tester.pump();
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('pushTokenChanged'),
        ),
        (_) {},
      );
      await tester.pump();
      expect(lookups, 1);
      expect(api.registrations, ['synthetic-older-address']);
      api.gate!.complete();
      await first;
      await tester.pump();
      expect(api.registrations, [
        'synthetic-older-address',
        'synthetic-newer-address',
      ]);
      expect(platform.registrationState, PushRegistrationState.ready);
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
    'automatic retries stop after five failures and explicit retry can recover',
    (tester) async {
      final api = PushApi()..failures = 5;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        if (call.method == 'pushToken') return 'synthetic-bounded-address';
        return null;
      });
      final platform = CallPlatform(
        channel: channel,
        enabled: true,
        retryDelay: const Duration(milliseconds: 1),
      );
      await platform.session(testSession(), api);
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(api.registrations.length, 5);
      expect(platform.registrationState, PushRegistrationState.failed);
      await platform.session(testSession(), api);
      expect(api.registrations.length, 5);
      await platform.retryRegistration();
      expect(api.registrations.length, 6);
      expect(platform.registrationState, PushRegistrationState.ready);
      platform.dispose();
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
