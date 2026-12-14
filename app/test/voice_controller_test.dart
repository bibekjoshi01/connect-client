import 'dart:async';
import 'dart:io';

import 'package:connect_mobile/calling/audio_device.dart';
import 'package:connect_mobile/calling/call_controller.dart';
import 'package:connect_mobile/calling/media_transport.dart';
import 'package:connect_mobile/calling/signaling_models.dart';
import 'package:connect_mobile/calling/speech_detection.dart';
import 'package:connect_mobile/calling/voice_controller.dart';
import 'package:flutter_test/flutter_test.dart';

import 'auth_fakes.dart';
import 'call_fakes.dart';
import 'voice_fakes.dart';

Future<void> tick() => Future<void>.delayed(Duration.zero);

class VoiceFixture {
  final socket = FakeSignalConnection();
  final audio = FakeAudioDevice();
  final media = FakeMediaConnection();
  late final CallController calls;
  late final VoiceController voice;
  VoiceFixture({
    Duration? timeout,
    Duration? recoveryTimeout,
    Future<MediaConnection> Function()? connect,
    FakeSignalConnection? restoredSignaling,
  }) {
    var signalConnections = 0;
    calls = CallController(
      connect: (_) async =>
          ++signalConnections == 1 ? socket : restoredSignaling ?? socket,
      retryDelay: const Duration(milliseconds: 1),
    );
    voice = VoiceController(
      origin: 'https://connect.test',
      calls: calls,
      audio: audio,
      session: () => testSession(),
      connect: (_, _) async => connect == null ? media : await connect(),
      setupTimeout: timeout ?? const Duration(seconds: 12),
      resumeTimeout: recoveryTimeout ?? const Duration(seconds: 8),
    );
    addTearDown(() {
      voice.dispose();
      calls.dispose();
    });
  }
  Future<void> ready() async {
    calls.setSession(testSession());
    await tick();
    socket.event(const SignalEvent(type: 'ready'));
  }

  Future<void> accepted() async {
    socket.event(SignalEvent(type: 'call', call: callSnapshot(incoming: true)));
    await voice.accept();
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
    await tick();
    await tick();
  }

  Future<void> connected() async {
    await accepted();
    media.source.add(const MediaEvent.ready());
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
    await tick();
  }
}

void main() {
  test(
    'a native speech warning belongs to the current authenticated call',
    () async {
      final f = VoiceFixture();
      await f.ready();
      await f.connected();
      f.audio.source.add(
        const AudioEvent(
          'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
          speechDetection: SpeechDetectionUpdate(score: 99),
        ),
      );
      expect(f.voice.speechDetection, isNull);
      f.audio.source.add(
        const AudioEvent(
          signalCallId,
          speechDetection: SpeechDetectionUpdate(score: 92),
        ),
      );
      expect(f.voice.speechDetection?.score, 92);
      expect(f.voice.status, VoiceStatus.active);
      f.calls.end();
      expect(f.voice.speechDetection, isNull);
    },
  );

  test('live media and audio controls survive signaling recovery', () async {
    final restored = FakeSignalConnection();
    final f = VoiceFixture(restoredSignaling: restored);
    await f.ready();
    await f.connected();
    final comparison = f.voice.security?.comparison;

    await f.socket.stream.close();
    expect(f.calls.recovering, isTrue);
    f.media.source.add(MediaEvent.packet(voicePacket(1)));
    await tick();
    expect(f.voice.status, VoiceStatus.active);
    expect(f.voice.reconnecting, isFalse);
    expect(f.audio.starts, 1);
    expect(f.audio.stopped, isEmpty);
    expect(f.voice.security?.comparison, comparison);
    await f.voice.toggleMute();
    expect(f.audio.muted, isTrue);

    await Future<void>.delayed(const Duration(milliseconds: 20));
    restored.event(const SignalEvent(type: 'ready'));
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
    expect(f.calls.recovering, isFalse);
    expect(f.voice.status, VoiceStatus.active);
    expect(f.audio.starts, 1);
    expect(f.voice.muted, isTrue);

    restored.event(
      SignalEvent(
        type: 'call',
        call: callSnapshot(
          incoming: true,
          phase: CallPhase.ended,
          version: 5,
          reason: 'hangup',
        ),
      ),
    );
    expect(f.audio.current, isNull);
    expect(f.media.closed, isTrue);
  });

  test('short audio stall recovers on the same authenticated media', () async {
    final f = VoiceFixture();
    await f.ready();
    await f.connected();
    final gap = Completer<void>();
    void detectGap() {
      if (f.voice.reconnecting && !gap.isCompleted) gap.complete();
    }

    f.voice.addListener(detectGap);
    try {
      await gap.future.timeout(const Duration(seconds: 4));
    } finally {
      f.voice.removeListener(detectGap);
    }
    expect(f.audio.starts, 1);
    expect(f.media.closed, isFalse);
    expect(f.voice.canControlAudio, isTrue);

    f.media.source.add(MediaEvent.packet(voicePacket(2)));
    await tick();
    expect(f.voice.status, VoiceStatus.active);
    expect(f.audio.starts, 1);
    expect(f.audio.stopped, isEmpty);
  });

  test(
    'outbound audio is acknowledged after the relay accepts its write',
    () async {
      final f = VoiceFixture();
      await f.ready();
      await f.connected();
      final write = f.media.sendResult = Completer<void>();
      final acknowledged = Completer<void>();
      final packet = voicePacket(10);
      f.audio.source.add(
        AudioEvent(
          signalCallId,
          packet: packet,
          acknowledgePacket: acknowledged.complete,
        ),
      );
      await tick();
      expect(f.media.sent, [packet]);
      expect(acknowledged.isCompleted, isFalse);
      write.complete();
      await acknowledged.future.timeout(const Duration(seconds: 1));
      expect(f.voice.status, VoiceStatus.active);
    },
  );

  test(
    'server-connected media is not active until endpoint authentication',
    () async {
      final f = VoiceFixture();
      f.audio.autoSecurity = false;
      await f.ready();
      await f.connected();
      expect(f.voice.status, isNot(VoiceStatus.active));
      expect(f.audio.lastContext!.peerCidn, peerCidn);
      expect(f.audio.lastContext!.localCidn, testSession().profile.cidn);
      f.audio.source.add(
        AudioEvent(signalCallId, security: const AudioSecurity()),
      );
      expect(f.voice.status, VoiceStatus.active);
      expect(f.voice.security!.comparison, isNull);
    },
  );
  test('Android mute never clears the independent in-app mute', () async {
    final f = VoiceFixture();
    await f.ready();
    await f.connected();
    await f.voice.toggleMute();
    expect(f.voice.muted, isTrue);
    f.audio.source.add(const AudioEvent(signalCallId, muted: true));
    expect(f.voice.systemMuted, isTrue);
    f.audio.source.add(const AudioEvent(signalCallId, muted: false));
    expect(f.voice.systemMuted, isFalse);
    expect(f.voice.muted, isTrue);
    await f.voice.toggleMute();
    expect(f.voice.muted, isFalse);
  });

  test('microphone never starts for ringing; active needs native audio and incoming packets', () async {
    final f = VoiceFixture();
    await f.ready();
    f.socket.event(
      SignalEvent(type: 'call', call: callSnapshot(incoming: true)),
    );
    await tick();
    expect(f.audio.starts, 0);
    await f.accepted();
    expect(f.audio.starts, 1);
    expect(f.voice.status, VoiceStatus.waiting);
    f.media.source.add(const MediaEvent.ready());
    f.socket.event(
      SignalEvent(
        type: 'call',
        call: callSnapshot(
          incoming: true,
          phase: CallPhase.connected,
          version: 3,
        ),
      ),
    );
    expect(f.voice.status, isNot(VoiceStatus.active));
    f.media.source.add(MediaEvent.packet(voicePacket(1)));
    await tick();
    expect(f.voice.status, VoiceStatus.active);
    await f.voice.toggleMute();
    expect(f.audio.muted, isTrue);
    expect(f.voice.muted, isTrue);
    await f.voice.toggleSpeaker();
    expect(f.audio.speakerOn, isTrue);
    expect(f.voice.speaker, isTrue);
  });
  test(
    'permission denial keeps the invite available without starting capture',
    () async {
      final f = VoiceFixture();
      await f.ready();
      f.audio.allowed = false;
      await f.voice.dial(peerCidn);
      expect(f.socket.commands, isEmpty);
      expect(f.audio.starts, 0);
      f.socket.event(
        SignalEvent(type: 'call', call: callSnapshot(incoming: true)),
      );
      await f.voice.accept();
      expect(f.socket.commands, isEmpty);
      expect(f.calls.call!.phase, CallPhase.ringing);
      expect(f.calls.message, 'Allow microphone access to answer.');
      expect(f.audio.starts, 0);
      f.audio.allowed = true;
      await f.voice.accept();
      expect(f.socket.commands.single['type'], 'accept');
      expect(f.audio.starts, 0); // Capture still requires server acceptance.
    },
  );
  test('established media resumes with the same consent and preserves mute/speaker', () async {
    final restored = FakeMediaConnection();
    var connections = 0;
    late final VoiceFixture f;
    f = VoiceFixture(
      connect: () async => ++connections == 1 ? f.media : restored,
    );
    await f.ready();
    await f.connected();
    await f.voice.toggleMute();
    await f.voice.toggleSpeaker();
    expect(f.voice.security?.comparison, '01010101');
    f.audio.autoSecurity = false;
    f.media.source.addError(const SignalingFailure('network'));
    await tick();
    expect(f.audio.current, isNull);
    await Future<void>.delayed(const Duration(milliseconds: 900));
    expect(f.voice.status, VoiceStatus.reconnecting);
    expect(f.voice.security, isNull);
    expect(f.audio.starts, 2);
    expect(f.audio.muted, isTrue);
    expect(f.audio.speakerOn, isTrue);
    restored.source.add(const MediaEvent.ready());
    f.audio.source.add(
      const AudioEvent(
        signalCallId,
        security: AudioSecurity(comparison: '02020202'),
      ),
    );
    restored.source.add(MediaEvent.packet(voicePacket(0, ssrc: 42)));
    await tick();
    expect(f.voice.status, VoiceStatus.active);
    expect(f.voice.security?.comparison, '02020202');
    expect(f.voice.muted, isTrue);
    expect(f.voice.speaker, isTrue);
    expect(f.socket.commands.map((e) => e['type']).toList(), ['accept']);
  });

  test('encrypted send backlog resumes with fresh media and never replays ciphertext', () async {
    final restored = FakeMediaConnection();
    var connections = 0;
    late final VoiceFixture f;
    f = VoiceFixture(
      connect: () async => ++connections == 1 ? f.media : restored,
    );
    await f.ready();
    await f.connected();
    f.media.sendResult = Completer<void>();
    for (var i = 0; i < 100; i++) {
      f.audio.source.add(AudioEvent(signalCallId, packet: voicePacket(i)));
    }
    expect(f.calls.call?.phase, CallPhase.connected);
    expect(f.audio.current, isNull);
    expect(f.media.closed, isTrue);
    f.media.sendResult!.complete();
    await tick();
    expect(f.media.sent.length, 1);
    await Future<void>.delayed(const Duration(milliseconds: 900));
    expect(f.voice.status, VoiceStatus.reconnecting);
    restored.source.add(const MediaEvent.ready());
    restored.source.add(MediaEvent.packet(voicePacket(0)));
    await tick();
    expect(f.voice.status, VoiceStatus.active);
    expect(restored.sent, isEmpty);
    expect(f.socket.commands.map((event) => event['type']), ['accept']);
  });
  test('a relay burst waits for native receive and drains in order on the same call', () async {
    final f = VoiceFixture();
    await f.ready();
    await f.connected();
    final nativeReceive = f.audio.playResult = Completer<bool>();
    final burst = List.generate(48, (i) => voicePacket(i + 1));
    f.audio.played.clear();
    for (final packet in burst) {
      f.media.source.add(MediaEvent.packet(packet));
    }
    expect(f.media.source.isPaused, isTrue);
    expect(f.audio.played, [burst.first]);
    expect(f.voice.status, VoiceStatus.active);
    expect(f.media.closed, isFalse);
    nativeReceive.complete(true);
    await tick();
    expect(f.audio.played, burst);
    expect(f.media.source.isPaused, isFalse);
    expect(f.calls.call?.phase, CallPhase.connected);
    expect(f.voice.status, VoiceStatus.active);
    expect(f.voice.security?.comparison, '01010101');
    expect(f.audio.starts, 1);
    expect(f.media.closed, isFalse);
  });
  test(
    'WebSocket delivers a relay burst through the paused native receiver',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final upgraded = Completer<WebSocket>();
      server.listen((request) async {
        final peer = await WebSocketTransformer.upgrade(
          request,
          protocolSelector: (protocols) => protocols.single,
        );
        addTearDown(peer.close);
        peer.listen((_) {});
        upgraded.complete(peer);
      });
      final transport = MediaTransport(
        Uri.parse('http://127.0.0.1:${server.port}'),
      );
      final f = VoiceFixture(
        connect: () => transport.connect(testToken, signalCallId),
      );
      final nativeReceive = f.audio.playResult = Completer<bool>();
      await f.ready();
      await f.accepted();
      final peer = await upgraded.future;
      peer.add('{"type":"ready"}');
      f.socket.event(
        SignalEvent(
          type: 'call',
          call: callSnapshot(
            incoming: true,
            phase: CallPhase.connected,
            version: 3,
          ),
        ),
      );
      final burst = List.generate(48, (i) => voicePacket(i + 1));
      await peer.addStream(Stream.fromIterable(burst));

      Future<void> expectReceived(int count) async {
        final deadline = Stopwatch()..start();
        while (f.audio.played.length < count &&
            deadline.elapsed < const Duration(seconds: 2)) {
          await Future<void>.delayed(const Duration(milliseconds: 1));
        }
        expect(f.audio.played.length, count);
      }

      await expectReceived(1);
      expect(f.audio.current, signalCallId);
      nativeReceive.complete(true);
      await expectReceived(burst.length);
      expect(f.audio.played, burst);
      expect(f.voice.status, VoiceStatus.active);
      expect(f.audio.starts, 1);
      expect(peer.readyState, WebSocket.open);
    },
  );
  test(
    'local hangup stops capture before waiting for a server acknowledgement',
    () async {
      final f = VoiceFixture();
      await f.ready();
      await f.connected();
      f.calls.end();
      expect(f.calls.call!.ended, isFalse);
      expect(f.calls.ending, isTrue);
      expect(f.audio.current, isNull);
      expect(f.voice.status, VoiceStatus.idle);
      expect(f.socket.commands.last['type'], 'hangup');
      await tick();
      expect(f.media.closed, isTrue);
    },
  );

  test(
    'hangup stops audio and closes media; late frames cannot restore it',
    () async {
      final f = VoiceFixture();
      await f.ready();
      await f.connected();
      final nativeReceive = f.audio.playResult = Completer<bool>();
      final inFlight = voicePacket(1);
      f.audio.played.clear();
      f.media.source.add(MediaEvent.packet(inFlight));
      f.media.source.add(MediaEvent.packet(voicePacket(2)));
      expect(f.media.source.isPaused, isTrue);
      f.socket.event(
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
      await tick();
      expect(f.audio.stopped, contains(signalCallId));
      expect(f.media.closed, isTrue);
      expect(f.voice.status, VoiceStatus.idle);
      expect(f.voice.muted, isFalse);
      nativeReceive.complete(true);
      await tick();
      expect(f.audio.played, [inFlight]);
      expect(f.voice.status, VoiceStatus.idle);
      f.audio.source.add(AudioEvent(signalCallId, packet: voicePacket(3)));
      expect(f.media.sent, isEmpty);
    },
  );
  test(
    'unrecoverable media outage closes signaling after bounded recovery',
    () async {
      final f = VoiceFixture(
        recoveryTimeout: const Duration(milliseconds: 100),
      );
      await f.ready();
      await f.connected();
      f.media.source.addError(const SignalingFailure('unavailable'));
      await Future<void>.delayed(const Duration(milliseconds: 700));
      expect(f.voice.status, VoiceStatus.failed);
      expect(f.calls.call!.ended, isTrue);
      expect(f.socket.closed, isTrue);
      expect(f.audio.stopped, contains(signalCallId));
    },
  );
  test('focus/background interruption stops the microphone and call', () async {
    final f = VoiceFixture();
    await f.ready();
    await f.connected();
    f.audio.source.add(const AudioEvent(signalCallId, error: 'interrupted'));
    await tick();
    expect(f.calls.call!.ended, isTrue);
    expect(f.audio.current, isNull);
  });
  test('a rejected media connection reports the voice service after permission and audio setup succeed', () async {
    final f = VoiceFixture(
      connect: () async => throw const SignalingFailure('unavailable'),
    );
    await f.ready();
    await f.accepted();

    expect(f.audio.starts, 1);
    expect(f.audio.current, isNull);
    expect(f.voice.status, VoiceStatus.failed);
    expect(f.calls.call!.ended, isTrue);
    expect(
      f.calls.message,
      'Could not connect to the voice service. Please try again.',
    );
  });
  test('pending native start and late media attachment lose authority after hangup', () async {
    final f = VoiceFixture();
    await f.ready();
    f.audio.startResult = Completer<bool>();
    await f.accepted();
    f.socket.event(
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
    f.audio.startResult!.complete(false);
    await tick();
    expect(f.audio.stopped, contains(signalCallId));
    expect(f.media.sent, isEmpty);
    expect(f.voice.status, VoiceStatus.idle);
  });
  test('stalled media setup has a deadline and never retries', () async {
    final f = VoiceFixture(timeout: const Duration(milliseconds: 20));
    await f.ready();
    await f.accepted();
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(f.voice.status, VoiceStatus.failed);
    expect(f.calls.call!.ended, isTrue);
    expect(f.audio.starts, 1);
  });
  test('media EOF before hangup stops capture without overwriting the final reason', () async {
    final f = VoiceFixture();
    await f.ready();
    await f.connected();
    await f.media.close();
    await tick();
    expect(f.audio.current, isNull);
    expect(f.calls.call!.ended, isFalse);
    f.socket.event(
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
    expect(f.calls.call!.reason, 'hangup');
    expect(f.voice.status, VoiceStatus.idle);
    expect(f.socket.closed, isFalse);
  });
  test(
    'relay loss before first audio can recover after both peers accept',
    () async {
      final first = FakeMediaConnection();
      final second = FakeMediaConnection();
      var attempts = 0;
      final f = VoiceFixture(
        connect: () async => ++attempts == 1 ? first : second,
      );
      await f.ready();
      await f.accepted();
      first.source.add(const MediaEvent.ready());
      f.socket.event(
        SignalEvent(
          type: 'call',
          call: callSnapshot(
            incoming: true,
            phase: CallPhase.connected,
            version: 3,
          ),
        ),
      );
      await tick();
      expect(f.voice.status, VoiceStatus.waiting);
      await first.close();
      await tick();
      expect(f.audio.current, isNull);
      await Future<void>.delayed(const Duration(milliseconds: 900));
      expect(attempts, 2);
      expect(f.voice.status, VoiceStatus.reconnecting);
      second.source.add(const MediaEvent.ready());
      second.source.add(MediaEvent.packet(voicePacket(0)));
      await tick();
      expect(f.voice.status, VoiceStatus.active);
      expect(f.socket.commands.map((command) => command['type']), ['accept']);
    },
  );

  test(
    'a server acceptance alone cannot authorize microphone capture',
    () async {
      final f = VoiceFixture();
      await f.ready();
      f.socket.event(
        SignalEvent(type: 'call', call: callSnapshot(incoming: true)),
      );
      f.socket.event(
        SignalEvent(
          type: 'call',
          call: callSnapshot(
            incoming: true,
            phase: CallPhase.accepted,
            version: 2,
          ),
        ),
      );
      await tick();
      expect(f.audio.starts, 0);
      expect(f.calls.call!.ended, isTrue);
    },
  );
}
