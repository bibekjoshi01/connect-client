import 'dart:convert';
import 'dart:io';

import 'package:connect_mobile/auth/auth_models.dart';
import 'package:connect_mobile/calling/call_controller.dart';
import 'package:connect_mobile/calling/voice_controller.dart';
import 'package:connect_mobile/calling/media_transport.dart';
import 'package:connect_mobile/calling/signaling_models.dart';
import 'package:connect_mobile/calling/signaling_transport.dart';
import 'package:flutter_test/flutter_test.dart';

import 'voice_fakes.dart';

Future<void> waitFor(bool Function() condition, String description) async {
  final deadline = DateTime.now().add(const Duration(seconds: 4));
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('Timed out waiting for $description');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  final fixturePath = Platform.environment['CONNECT_SIGNALING_FIXTURE'];
  test(
    'two Dart clients interoperate with the actual Go signaling service',
    () async {
      final fixture = jsonDecode(
        await File(fixturePath!).readAsString(),
      ) as Map<String, dynamic>;
      final origin = Uri.parse(fixture['origin'] as String);
      // This fixture is local synthetic test data, never a production endpoint.
      expect(origin.scheme, 'http');
      expect(origin.host, '127.0.0.1');
      final caller = AccountSession.fromJson(
        fixture['Caller'] as Map<String, dynamic>,
      );
      final callee = AccountSession.fromJson(
        fixture['Callee'] as Map<String, dynamic>,
      );
      final a = CallController(
        connect: SignalingTransport(baseUrl: origin).connect,
      );
      final b = CallController(
        connect: SignalingTransport(baseUrl: origin).connect,
      );
      addTearDown(a.dispose);
      addTearDown(b.dispose);
      a.setSession(caller);
      b.setSession(callee);
      await waitFor(
        () =>
            a.status == SignalingStatus.ready &&
            b.status == SignalingStatus.ready,
        'both clients ready',
      );

      a.invite(callee.profile.cidn);
      await waitFor(
        () =>
            a.call?.phase == CallPhase.ringing &&
            b.call?.phase == CallPhase.ringing &&
            !a.busy,
        'routed invite',
      );
      expect(b.call!.incoming, isTrue);
      expect(b.call!.peerCidn, caller.profile.cidn);
      expect(a.call!.id, b.call!.id);
      b.accept();
      await waitFor(
        () =>
            a.call?.phase == CallPhase.accepted &&
            b.call?.phase == CallPhase.accepted &&
            !b.busy,
        'accepted call',
      );
      a.end();
      await waitFor(
        () => a.call?.ended == true && b.call?.ended == true,
        'caller hangup',
      );
      expect(b.call!.reason, 'hangup');

      b.invite(caller.profile.cidn);
      await waitFor(
        () =>
            a.call?.phase == CallPhase.ringing &&
            b.call?.phase == CallPhase.ringing &&
            !b.busy,
        'reverse invite',
      );
      expect(a.call!.incoming, isTrue);
      a.end();
      await waitFor(
        () => a.call?.ended == true && b.call?.ended == true,
        'callee rejection',
      );
      expect(b.call!.reason, 'rejected');

      a.invite(callee.profile.cidn);
      await waitFor(
        () =>
            a.call?.phase == CallPhase.ringing &&
            b.call?.phase == CallPhase.ringing &&
            !a.busy,
        'next invite',
      );
      a.end();
      await waitFor(
        () => a.call?.ended == true && b.call?.ended == true,
        'caller cancellation',
      );
      expect(b.call!.reason, 'cancelled');

      a.invite('1234567890');
      await waitFor(() => a.call?.ended == true && !a.busy, 'unavailable peer');
      expect(a.call!.reason, 'unavailable');
      expect(a.status, SignalingStatus.ready);

      b.invite(caller.profile.cidn);
      await waitFor(
        () =>
            a.call?.phase == CallPhase.ringing &&
            b.call?.phase == CallPhase.ringing &&
            !b.busy,
        'final invite',
      );
      b.setSession(null);
      await waitFor(() => a.call?.ended == true, 'peer disconnect');
      expect(a.call!.reason, 'disconnected');
      expect(b.call, isNull);
    },
    skip: fixturePath == null
        ? 'Run make signaling-interop from connect-server.'
        : false,
  );
  test(
    'two voice controllers exchange media, mute and hang up through Go',
    () async {
      final fixture = jsonDecode(
        await File(fixturePath!).readAsString(),
      ) as Map<String, dynamic>;
      final origin = Uri.parse(fixture['origin'] as String);
      expect(origin.scheme, 'http');
      expect(origin.host, '127.0.0.1');
      final caller = AccountSession.fromJson(
        fixture['Caller'] as Map<String, dynamic>,
      );
      final callee = AccountSession.fromJson(
        fixture['Callee'] as Map<String, dynamic>,
      );
      late SignalConnection callerSignal;
      final a = CallController(
        connect: (token) async =>
            callerSignal = await SignalingTransport(baseUrl: origin)
                .connect(token),
      );
      final b = CallController(
        connect: SignalingTransport(baseUrl: origin).connect,
      );
      final audioA = FakeAudioDevice(generate: true, payload: 0xce);
      final audioB = FakeAudioDevice(generate: true, payload: 0x4e);
      late MediaConnection callerMedia;
      final voiceA = VoiceController(
        origin: 'https://connect.test',
        calls: a,
        audio: audioA,
        session: () => caller,
        connect: (token, id) async =>
            callerMedia = await MediaTransport(origin).connect(token, id),
      );
      final voiceB = VoiceController(
        origin: 'https://connect.test',
        calls: b,
        audio: audioB,
        session: () => callee,
        connect: MediaTransport(origin).connect,
      );
      addTearDown(() {
        voiceA.dispose();
        voiceB.dispose();
        a.dispose();
        b.dispose();
      });
      a.setSession(caller);
      b.setSession(callee);
      await waitFor(
        () =>
            a.status == SignalingStatus.ready &&
            b.status == SignalingStatus.ready,
        'voice signaling ready',
      );
      await voiceA.dial(callee.profile.cidn);
      await waitFor(
        () =>
            a.call?.phase == CallPhase.ringing &&
            b.call?.phase == CallPhase.ringing &&
            !a.busy,
        'voice invite',
      );
      await voiceB.accept();
      await waitFor(
        () =>
            voiceA.status == VoiceStatus.active &&
            voiceB.status == VoiceStatus.active,
        'two-way voice transports',
      );
      expect(a.call!.phase, CallPhase.connected);
      expect(audioA.played.last[12], 0x4e);
      expect(audioB.played.last[12], 0xce);
      await voiceA.toggleMute();
      await waitFor(
        () => audioB.played.last.skip(12).every((sample) => sample == 0xff),
        'encoded mute silence',
      );
      expect(voiceA.muted, isTrue);
      await voiceB.toggleSpeaker();
      expect(voiceB.speaker, isTrue);
      final originalId = a.call!.id;
      final starts = audioA.starts;
      await callerMedia.close();
      await waitFor(
        () =>
            audioA.starts > starts &&
            voiceA.status == VoiceStatus.active &&
            voiceB.status == VoiceStatus.active,
        'media reconnection',
      );
      expect(a.call!.id, originalId);
      expect(voiceA.muted, isTrue);
      expect(voiceB.speaker, isTrue);
      final callerStarts = audioA.starts;
      final calleeStarts = audioB.starts;
      final callerPlayed = audioA.played.length;
      final calleePlayed = audioB.played.length;
      final version = a.call!.version;
      await callerSignal.close();
      await waitFor(
        () =>
            a.hasCurrentCallSnapshot &&
            a.call!.version > version &&
            !a.recovering &&
            voiceA.status == VoiceStatus.active &&
            voiceB.status == VoiceStatus.active &&
            audioA.played.length > callerPlayed &&
            audioB.played.length > calleePlayed,
        'signaling recovery with continuous media',
      );
      expect(audioA.starts, callerStarts);
      expect(audioB.starts, calleeStarts);
      expect(a.call!.id, originalId);
      expect(voiceA.muted, isTrue);
      expect(voiceB.speaker, isTrue);
      a.end();
      await waitFor(
        () => a.call?.ended == true && b.call?.ended == true,
        'voice hangup',
      );
      expect(audioA.current, isNull);
      expect(audioB.current, isNull);
      expect(a.call!.reason, 'hangup');
      expect(b.call!.reason, 'hangup');
    },
    skip: fixturePath == null
        ? 'Run make signaling-interop from connect-server.'
        : false,
  );
}
