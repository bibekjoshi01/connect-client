import 'dart:async';
import 'dart:typed_data';

import 'package:connect_mobile/auth/auth_models.dart';
import 'package:connect_mobile/calling/audio_device.dart';
import 'package:connect_mobile/calling/call_controller.dart';
import 'package:connect_mobile/calling/media_transport.dart';
import 'package:connect_mobile/calling/voice_controller.dart';

Uint8List voicePacket(
  int seq, {
  int? timestamp,
  int ssrc = 1,
  int payload = 0xce,
}) {
  final packet = Uint8List(172)..fillRange(12, 172, payload);
  final data = ByteData.sublistView(packet);
  packet[0] = 0x80;
  data.setUint16(2, seq & 0xffff);
  data.setUint32(4, (timestamp ?? seq * 160) & 0xffffffff);
  data.setUint32(8, ssrc);
  return packet;
}

class FakeAudioDevice implements AudioDevice {
  FakeAudioDevice({this.generate = false, this.payload = 0xce});
  final bool generate;
  final int payload;
  final source = StreamController<AudioEvent>.broadcast(sync: true);
  bool allowed = true, muted = false, speakerOn = false;
  bool autoSecurity = true;
  int verifications = 0;
  CallAudioContext? lastContext;
  String? current;
  int starts = 0;
  final stopped = <String>[];
  final played = <Uint8List>[];
  Timer? clock;
  Completer<bool>? permissionResult;
  Completer<bool>? startResult;
  Completer<bool>? playResult;
  @override
  Stream<AudioEvent> get events => source.stream;
  @override
  Future<bool> permission() async => permissionResult?.future ?? allowed;
  @override
  Future<bool> start(
    String callId, {
    required int ssrc,
    required int sequence,
    required int timestamp,
    required CallAudioContext context,
  }) async {
    lastContext = context;
    starts++;
    current = callId;
    if (startResult != null) return startResult!.future;
    if (generate) {
      var seq = sequence, stamp = timestamp;
      clock = Timer.periodic(const Duration(milliseconds: 20), (_) {
        if (current != callId) return;
        source.add(
          AudioEvent(
            callId,
            packet: voicePacket(
              seq,
              timestamp: stamp,
              ssrc: ssrc,
              payload: muted ? 0xff : payload,
            ),
          ),
        );
        seq = (seq + 1) & 0xffff;
        stamp = (stamp + 160) & 0xffffffff;
      });
    }
    return false;
  }

  @override
  Future<void> transportReady(String callId, {String? iceConfig}) async {
    if (!autoSecurity) return;
    source.add(
      AudioEvent(
        callId,
        security: AudioSecurity(
          local: 'a' * 64,
          peer: 'b' * 64,
          comparison: '01' * 12,
        ),
      ),
    );
  }

  @override
  Future<void> verifyPeer(
    String callId,
    CallAudioContext context,
    String fingerprint, {
    required bool replace,
    String? comparison,
  }) async {
    verifications++;
  }

  @override
  Future<bool> receive(String callId, Uint8List packet) async {
    if (current != callId) return false;
    played.add(packet);
    return playResult?.future ?? true;
  }

  @override
  Future<bool> mute(String callId, bool value) async {
    muted = value;
    return current == callId;
  }

  @override
  Future<bool> speaker(String callId, bool value) async {
    speakerOn = value;
    return value;
  }

  @override
  Future<void> stop(String callId) async {
    stopped.add(callId);
    if (current == callId) {
      current = null;
      clock?.cancel();
      clock = null;
    }
  }

  @override
  void dispose() {
    clock?.cancel();
    unawaited(source.close());
  }
}

class FakeMediaConnection implements MediaConnection {
  final source = StreamController<MediaEvent>(sync: true);
  final sent = <Uint8List>[];
  bool closed = false;
  Completer<void>? sendResult;
  @override
  Stream<MediaEvent> get events => source.stream;
  @override
  Future<void> send(Uint8List packet) async {
    sent.add(packet);
    await sendResult?.future;
  }

  @override
  Future<void> close() async {
    closed = true;
    unawaited(source.close());
  }
}

VoiceController fixtureVoice(
  CallController calls,
  AccountSession? Function() session, {
  FakeAudioDevice? audio,
  FakeMediaConnection? media,
}) => VoiceController(
  origin: 'https://connect.test',
  calls: calls,
  audio: audio ?? FakeAudioDevice(),
  session: session,
  connect: (_, _) async {
    final socket = media ?? FakeMediaConnection();
    scheduleMicrotask(() => socket.source.add(const MediaEvent.ready()));
    return socket;
  },
);
