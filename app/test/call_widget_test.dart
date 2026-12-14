import 'dart:async';

import 'package:connect_mobile/app/connect_app.dart';
import 'package:connect_mobile/auth/auth_controller.dart';
import 'package:connect_mobile/calling/call_controller.dart';
import 'package:connect_mobile/calling/call_platform.dart';
import 'package:connect_mobile/calling/audio_device.dart';
import 'package:connect_mobile/calling/signaling_models.dart';
import 'package:connect_mobile/calling/media_transport.dart';
import 'package:connect_mobile/calling/speech_detection.dart';
import 'package:connect_mobile/contacts/contacts.dart';
import 'package:connect_mobile/screens/call_screen.dart';
import 'package:connect_mobile/screens/settings_pages.dart';
import 'package:connect_mobile/recents/recents.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'auth_fakes.dart';
import 'call_fakes.dart';
import 'voice_fakes.dart';
import 'contact_fakes.dart';

class PendingAudioDevice extends FakeAudioDevice {
  Completer<void>? reply;
  int muteRequests = 0, speakerRequests = 0;

  @override
  Future<bool> mute(String callId, bool value) async {
    muteRequests++;
    await reply?.future;
    return super.mute(callId, value);
  }

  @override
  Future<bool> speaker(String callId, bool value) async {
    speakerRequests++;
    await reply?.future;
    return super.speaker(callId, value);
  }
}

void resumeApp(WidgetTester tester) {
  if (tester.binding.lifecycleState == AppLifecycleState.paused) {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
  }
  if (tester.binding.lifecycleState == AppLifecycleState.hidden) {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
  }
  if (tester.binding.lifecycleState != AppLifecycleState.resumed) {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  }
}

Future<void> tap(WidgetTester tester, String key) async {
  final finder = find.byKey(ValueKey(key));
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<(CallController, FakeSignalConnection, AuthController, FakeAuthApi)>
boot(
  WidgetTester tester, {
  FakeAudioDevice? audio,
  FakeMediaConnection? media,
  bool ready = true,
  MemoryContactsStore? contacts,
  CallPlatform? platform,
}) async {
  final socket = FakeSignalConnection();
  final calls = CallController(connect: (_) async => socket);
  final api = FakeAuthApi();
  final auth = AuthController(
    api: api,
    store: MemorySessionStore()..value = testSession(),
  );
  await tester.pumpWidget(
    ConnectApp(
      auth: auth,
      calls: calls,
      platform: platform,
      voice: fixtureVoice(
        calls,
        () => auth.session,
        audio: audio,
        media: media,
      ),
      contactsStore: (_, _) => contacts ?? MemoryContactsStore(),
      recentsStore: (_, _) => MemoryRecentsStore(),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
  if (ready) {
    socket.event(const SignalEvent(type: 'ready'));
    await tester.pumpAndSettle();
  }
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    resumeApp(tester);
    await tester.pump();
  });
  return (calls, socket, auth, api);
}

void main() {
  testWidgets(
    'call setup prompts without requesting Android access until tapped',
    (tester) async {
      const channel = MethodChannel('test/call_setup');
      var notifications = false;
      var backgroundRestricted = true;
      final requests = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        switch (call.method) {
          case 'capabilities':
            return {
              'push': false,
              'notifications': notifications,
              'incoming_channel': true,
              'microphone': true,
              'background_restricted': backgroundRestricted,
            };
          case 'notificationPermission':
            requests.add(call.method);
            return notifications = true;
          case 'appSettings':
            requests.add(call.method);
            backgroundRestricted = false;
        }
        return null;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );

      await boot(
        tester,
        platform: CallPlatform(channel: channel, enabled: true),
      );
      await tap(tester, 'review-call-permissions');
      expect(requests, isEmpty);
      await tap(tester, 'enable-call-notifications');
      final background = find.text('Background Activity');
      await tester.ensureVisible(background);
      await tester.pumpAndSettle();
      await tester.tap(background);
      await tester.pumpAndSettle();
      expect(requests, ['notificationPermission', 'appSettings']);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('review-call-permissions')),
        findsNothing,
      );
    },
  );

  testWidgets('background notification Answer resumes into connected call UI', (
    tester,
  ) async {
    const channel = MethodChannel('connect/call_system');
    Map<String, dynamic>? action;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      if (call.method == 'initialize') return true;
      if (call.method == 'action') {
        final queued = action;
        action = null;
        return queued;
      }
      if (call.method == 'capabilities') return {'push': false};
      return null;
    });
    final sockets = <FakeSignalConnection>[];
    final calls = CallController(
      connect: (_) async {
        final socket = FakeSignalConnection();
        sockets.add(socket);
        return socket;
      },
    );
    final audio = FakeAudioDevice(), media = FakeMediaConnection();
    final auth = AuthController(
      api: FakeAuthApi(),
      store: MemorySessionStore()..value = testSession(),
    );
    final voice = fixtureVoice(
      calls,
      () => auth.session,
      audio: audio,
      media: media,
    );
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      resumeApp(tester);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      );
      await tester.pump();
    });
    await tester.pumpWidget(
      ConnectApp(
        auth: auth,
        calls: calls,
        voice: voice,
        platform: CallPlatform(channel: channel, enabled: true),
        contactsStore: (_, _) => MemoryContactsStore(),
        recentsStore: (_, _) => MemoryRecentsStore(),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    sockets.first.event(const SignalEvent(type: 'ready'));
    sockets.first.event(
      SignalEvent(type: 'call', call: callSnapshot(incoming: true)),
    );
    await tester.pumpAndSettle();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    sockets.first.stream.addError(const SignalingFailure('unavailable'));
    await tester.pumpAndSettle();
    expect(calls.status, SignalingStatus.offline);
    action = {'call_id': signalCallId, 'action': 'answer'};
    resumeApp(tester);
    await tester.pumpAndSettle();
    expect(sockets, hasLength(2));
    final restored = sockets.last;
    restored.event(const SignalEvent(type: 'ready'));
    await tester.pump();
    expect(restored.commands, isEmpty);
    restored.event(
      SignalEvent(type: 'call', call: callSnapshot(incoming: true, version: 2)),
    );
    await tester.pumpAndSettle();
    expect(restored.commands.map((c) => c['type']), ['accept']);
    restored.event(
      SignalEvent(
        type: 'call',
        call: callSnapshot(
          incoming: true,
          phase: CallPhase.accepted,
          version: 3,
        ),
      ),
    );
    restored.event(
      SignalEvent(
        type: 'ack',
        requestId: restored.commands.single['request_id'],
        callId: signalCallId,
      ),
    );
    await tester.pumpAndSettle();
    restored.event(
      SignalEvent(
        type: 'call',
        call: callSnapshot(
          incoming: true,
          phase: CallPhase.connected,
          version: 4,
        ),
      ),
    );
    media.source.add(MediaEvent.packet(voicePacket(0)));
    await tester.pumpAndSettle();
    expect(voice.status.name, 'active');
    expect(audio.starts, 1);
    expect(find.textContaining('Connected ·'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      null,
    );
    await tester.pump();
  });
  testWidgets(
    'connected calls display four live emojis without a confirmation step',
    (tester) async {
      final audio = FakeAudioDevice(), media = FakeMediaConnection();
      final (_, socket, _, _) = await boot(tester, audio: audio, media: media);
      socket.event(
        SignalEvent(type: 'call', call: callSnapshot(incoming: true)),
      );
      await tester.pumpAndSettle();
      await tap(tester, 'accept-call');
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
        SignalEvent(
          type: 'ack',
          requestId: socket.commands.last['request_id'],
          callId: signalCallId,
        ),
      );
      await tester.pumpAndSettle();
      socket.event(
        SignalEvent(
          type: 'call',
          call: callSnapshot(
            incoming: true,
            phase: CallPhase.connected,
            version: 3,
          ),
        ),
      );
      media.source.add(MediaEvent.packet(voicePacket(0)));
      await tester.pumpAndSettle();
      final emojis = find.byKey(const ValueKey('security-emojis'));
      expect(emojis, findsOneWidget);
      expect(
        find.descendant(of: emojis, matching: find.text('🐱')),
        findsNWidgets(4),
      );
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(CheckboxListTile), findsNothing);

      audio.source.add(
        const AudioEvent(
          signalCallId,
          security: AudioSecurity(comparison: '02020202'),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: emojis, matching: find.text('🐱')),
        findsNothing,
      );
      expect(
        find.descendant(of: emojis, matching: find.text('🐭')),
        findsNWidgets(4),
      );
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('ordinary connection setup stays local to call actions', (
    tester,
  ) async {
    final audio = FakeAudioDevice();
    final contacts = MemoryContactsStore()
      ..values = [const Contact(cidn: peerCidn, name: 'Bob')];
    final (calls, socket, _, _) = await boot(
      tester,
      audio: audio,
      ready: false,
      contacts: contacts,
    );
    expect(calls.status, SignalingStatus.connecting);
    expect(find.byType(MaterialBanner), findsNothing);
    expect(find.text('Connecting for calls…'), findsNothing);
    final button = find.byKey(const ValueKey('start-call'));
    expect(tester.widget<IconButton>(button).onPressed, isNull);
    expect(
      find.descendant(
        of: button,
        matching: find.byType(CircularProgressIndicator),
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('contacts-tab')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(const ValueKey('contact-$peerCidn')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(const ValueKey('call-contact-detail')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      find.text('Getting calling ready. Please try again in a moment.'),
      findsOneWidget,
    );
    expect(socket.commands, isEmpty);
    expect(audio.starts, 0);
    expect(find.byType(CallScreen), findsNothing);

    socket.event(const SignalEvent(type: 'ready'));
    await tester.pumpAndSettle();
    expect(socket.commands, isEmpty);
    expect(audio.starts, 0);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tap(tester, 'keypad-tab');
    expect(tester.widget<IconButton>(button).onPressed, isNotNull);
    expect(
      find.descendant(
        of: button,
        matching: find.byType(CircularProgressIndicator),
      ),
      findsNothing,
    );
    expect(find.byType(MaterialBanner), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('connection failure remains visible and retry is explicit', (
    tester,
  ) async {
    final (calls, socket, _, _) = await boot(tester, ready: false);
    socket.stream.addError(StateError('synthetic connection failure'));
    await tester.pumpAndSettle();
    expect(calls.status, SignalingStatus.offline);
    expect(find.byType(MaterialBanner), findsOneWidget);
    final retry = tester.widget<TextButton>(
      find.byKey(const ValueKey('reconnect-calls')),
    );
    expect(retry.onPressed, isNotNull);
    expect(socket.commands, isEmpty);
  });

  testWidgets(
    'incoming call appears over settings and waits for server accept/end',
    (tester) async {
      final (calls, socket, _, _) = await boot(tester);
      await tap(tester, 'home-tab');
      socket.event(
        SignalEvent(type: 'call', call: callSnapshot(incoming: true)),
      );
      await tester.pumpAndSettle();
      expect(find.text('Incoming call'), findsOneWidget);
      expect(find.text('@bob'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(CallScreen), findsOneWidget);
      await tap(tester, 'accept-call');
      expect(socket.commands.single['type'], 'accept');
      expect(find.text('Incoming call'), findsOneWidget);
      expect(calls.busy, isTrue);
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
        SignalEvent(
          type: 'ack',
          requestId: socket.commands.last['request_id'],
          callId: signalCallId,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Connecting audio…'), findsOneWidget);
      expect(find.text('End-to-end encrypted'), findsOneWidget);
      expect(find.byKey(const ValueKey('mute-control')), findsNothing);
      await tap(tester, 'end-call');
      expect(socket.commands.last['type'], 'hangup');
      expect(find.text('Ending call…'), findsOneWidget);
      socket.event(
        SignalEvent(
          type: 'call',
          call: callSnapshot(
            incoming: true,
            phase: CallPhase.ended,
            version: 3,
            reason: 'hangup',
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tap(tester, 'close-call');
      expect(find.byType(CallScreen), findsNothing);
      expect(calls.call, isNull);
      expect(find.byKey(const ValueKey('edit-profile')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'outgoing call cancellation is sent and keypad input is preserved',
    (tester) async {
      final (_, socket, _, _) = await boot(tester);
      for (final digit in peerCidn.split('')) {
        await tap(tester, 'dial-$digit');
      }
      await tap(tester, 'start-call');
      expect(find.text('Calling…'), findsOneWidget);
      socket.event(SignalEvent(type: 'call', call: callSnapshot()));
      socket.event(
        SignalEvent(
          type: 'ack',
          requestId: socket.commands.last['request_id'],
          callId: signalCallId,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Calling…'), findsOneWidget);
      expect(find.text('Ringing…'), findsNothing);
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
            deadline: DateTime.now().toUtc().add(const Duration(seconds: 25)),
            alerted: true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Ringing…'), findsOneWidget);
      await tap(tester, 'end-call');
      expect(socket.commands.last['type'], 'cancel');
      expect(find.text('Ending call…'), findsOneWidget);
      socket.event(
        SignalEvent(
          type: 'call',
          call: callSnapshot(
            phase: CallPhase.ended,
            version: 3,
            reason: 'cancelled',
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tap(tester, 'close-call');
      expect(find.text('987-654-3210'), findsOneWidget);
    },
  );

  testWidgets(
    'socket loss ends the UI without discarding a valid auth session',
    (tester) async {
      final (_, socket, auth, _) = await boot(tester);
      socket.event(
        SignalEvent(type: 'call', call: callSnapshot(incoming: true)),
      );
      await tester.pumpAndSettle();
      socket.stream.addError(const SignalingFailure('unavailable'));
      await tester.pumpAndSettle();
      expect(find.text('Connection lost'), findsOneWidget);
      expect(auth.session, isNotNull);
      await tap(tester, 'close-call');
      expect(find.byKey(const ValueKey('reconnect-calls')), findsOneWidget);
    },
  );

  testWidgets('revoked account clears call route and returns to auth', (
    tester,
  ) async {
    final (calls, socket, auth, api) = await boot(tester);
    socket.event(SignalEvent(type: 'call', call: callSnapshot(incoming: true)));
    await tester.pumpAndSettle();
    api.revoked = true;
    await auth.validateSession();
    await tester.pumpAndSettle();
    expect(find.byType(CallScreen), findsNothing);
    expect(calls.call, isNull);
    expect(socket.closed, isTrue);
    expect(find.byKey(const ValueKey('cidn-field')), findsOneWidget);
  });

  testWidgets(
    'ongoing voice survives pause and closes idle signaling after a background hangup',
    (tester) async {
      final audio = FakeAudioDevice(), media = FakeMediaConnection();
      final (calls, socket, _, _) = await boot(
        tester,
        audio: audio,
        media: media,
      );
      socket.event(
        SignalEvent(type: 'call', call: callSnapshot(incoming: true)),
      );
      await tester.pumpAndSettle();
      await tap(tester, 'accept-call');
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
        SignalEvent(
          type: 'ack',
          requestId: socket.commands.last['request_id'],
          callId: signalCallId,
        ),
      );
      await tester.pumpAndSettle();
      socket.event(
        SignalEvent(
          type: 'call',
          call: callSnapshot(
            incoming: true,
            phase: CallPhase.connected,
            version: 3,
          ),
        ),
      );
      media.source.add(MediaEvent.packet(voicePacket(0)));
      await tester.pumpAndSettle();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(socket.closed, isFalse);
      expect(audio.current, signalCallId);
      socket.event(
        SignalEvent(
          type: 'call',
          call: callSnapshot(
            incoming: true,
            phase: CallPhase.ended,
            version: 4,
            reason: 'hangup',
          ),
        ),
      );
      await tester.pump();
      expect(audio.current, isNull);
      expect(socket.closed, isTrue);
      expect(calls.call?.reason, 'hangup');
      await tester.pumpWidget(const SizedBox.shrink());
      resumeApp(tester);
      await tester.pump();
    },
  );

  testWidgets('detection is off until enabled in Privacy & Device', (
    tester,
  ) async {
    const channel = MethodChannel('connect/preferences');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var saved = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'speechDetectionEnabled') return saved;
      if (call.method == 'setSpeechDetectionEnabled') {
        saved = call.arguments as bool;
        return true;
      }
      return false;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    await tester.pumpWidget(const MaterialApp(home: PrivacyScreen()));
    await tester.pumpAndSettle();
    final setting = find.widgetWithText(
      SwitchListTile,
      'Detect Synthetic Speech',
    );
    expect(tester.widget<SwitchListTile>(setting).value, isFalse);
    await tester.ensureVisible(setting);
    await tester.tap(setting);
    await tester.pumpAndSettle();
    expect(saved, isTrue);
    expect(tester.widget<SwitchListTile>(setting).value, isTrue);
  });

  testWidgets('connected mute and speaker controls work during a warning', (
    tester,
  ) async {
    final audio = PendingAudioDevice(), media = FakeMediaConnection();
    final (_, socket, _, _) = await boot(tester, audio: audio, media: media);
    socket.event(SignalEvent(type: 'call', call: callSnapshot(incoming: true)));
    await tester.pumpAndSettle();
    await tap(tester, 'accept-call');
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
      SignalEvent(
        type: 'ack',
        requestId: socket.commands.last['request_id'],
        callId: signalCallId,
      ),
    );
    await tester.pumpAndSettle();
    socket.event(
      SignalEvent(
        type: 'call',
        call: callSnapshot(
          incoming: true,
          phase: CallPhase.connected,
          version: 3,
        ),
      ),
    );
    media.source.add(MediaEvent.packet(voicePacket(0)));
    await tester.pumpAndSettle();
    expect(find.textContaining('Connected ·'), findsOneWidget);
    audio.source.add(
      const AudioEvent(
        signalCallId,
        speechDetection: SpeechDetectionUpdate(
          input: SpeechInputState.checking,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Speech detection active'), findsOneWidget);
    audio.source.add(
      const AudioEvent(
        signalCallId,
        speechDetection: SpeechDetectionUpdate(score: 92),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Possible Synthetic Speech'), findsOneWidget);
    expect(find.text('Speech detection active'), findsNothing);
    expect(find.textContaining('92%'), findsNothing);
    final mute = find.byKey(const ValueKey('mute-control'));
    final speaker = find.byKey(const ValueKey('speaker-control'));
    Color? background(Finder button) => tester
        .widget<Material>(
          find.descendant(of: button, matching: find.byType(Material)).first,
        )
        .color;
    final muteBackground = background(mute);
    final speakerBackground = background(speaker);
    audio.reply = Completer<void>();
    await tester.tap(mute);
    await tester.pump(const Duration(milliseconds: 250));
    expect(audio.muted, isFalse);
    expect(tester.widget<IconButton>(mute).onPressed, isNull);
    expect(tester.widget<IconButton>(speaker).onPressed, isNull);
    expect(background(mute), muteBackground);
    expect(background(speaker), speakerBackground);
    await tester.tap(mute);
    expect(audio.muteRequests, 1);
    audio.reply!.complete();
    await tester.pumpAndSettle();
    expect(audio.muted, isTrue);
    expect(find.byTooltip('Unmute'), findsOneWidget);
    expect(find.text('Mute'), findsOneWidget);
    final selectedMuteBackground = background(mute);
    audio.reply = Completer<void>();
    await tester.tap(speaker);
    await tester.pump(const Duration(milliseconds: 250));
    expect(audio.speakerOn, isFalse);
    expect(background(mute), selectedMuteBackground);
    expect(background(speaker), speakerBackground);
    await tester.tap(speaker);
    expect(audio.speakerRequests, 1);
    audio.reply!.complete();
    await tester.pumpAndSettle();
    expect(audio.speakerOn, isTrue);
    expect(find.byTooltip('Turn speaker off'), findsOneWidget);
    expect(find.text('Speaker'), findsOneWidget);
    await tap(tester, 'end-call');
    expect(find.textContaining('Possible Synthetic Speech'), findsNothing);
    expect(socket.commands.last['type'], 'hangup');
    socket.event(
      SignalEvent(
        type: 'call',
        call: callSnapshot(
          incoming: true,
          phase: CallPhase.ended,
          version: 4,
          reason: 'hangup',
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(audio.current, isNull);
  });
  for (final layout in [
    (const Size(360, 640), 1.0),
    (const Size(320, 568), 3.0),
    (const Size(740, 360), 1.0),
  ]) {
    testWidgets('live call states fit ${layout.$1} at ${layout.$2}x text', (
      tester,
    ) async {
      tester.view.physicalSize = layout.$1;
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = layout.$2;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final audio = FakeAudioDevice(), media = FakeMediaConnection();
      final (_, socket, _, _) = await boot(tester, audio: audio, media: media);
      socket.event(
        SignalEvent(type: 'call', call: callSnapshot(incoming: true)),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        find.descendant(
          of: find.byType(CallScreen),
          matching: find.byType(Scrollable),
        ),
        findsNothing,
      );
      final peer = find.byKey(const ValueKey('call-peer'));
      final position = tester.getCenter(peer);
      await tester.drag(peer, const Offset(0, -80));
      await tester.pumpAndSettle();
      expect(tester.getCenter(peer), position);
      expect(socket.commands, isEmpty);
      final decline = tester.getCenter(find.byKey(const ValueKey('end-call')));
      final answer = tester.getCenter(
        find.byKey(const ValueKey('accept-call')),
      );
      expect(decline.dx, lessThan(answer.dx));
      expect(decline.dy, answer.dy);
      await tap(tester, 'accept-call');
      expect(socket.commands.single['type'], 'accept');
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
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      socket.event(
        SignalEvent(
          type: 'ack',
          requestId: socket.commands.last['request_id'],
          callId: signalCallId,
        ),
      );
      socket.event(
        SignalEvent(
          type: 'call',
          call: callSnapshot(
            incoming: true,
            phase: CallPhase.connected,
            version: 3,
          ),
        ),
      );
      media.source.add(MediaEvent.packet(voicePacket(0)));
      await tester.pumpAndSettle();
      expect(find.textContaining('Connected ·'), findsOneWidget);
      await tap(tester, 'mute-control');
      await tap(tester, 'speaker-control');
      expect(audio.muted, isTrue);
      expect(audio.speakerOn, isTrue);
      expect(tester.takeException(), isNull);
      socket.event(
        SignalEvent(
          type: 'call',
          call: callSnapshot(
            incoming: true,
            phase: CallPhase.ended,
            version: 4,
            reason: 'setup_timeout',
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Call setup timed out'), findsOneWidget);
    });
  }
}
