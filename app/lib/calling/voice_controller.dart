import 'dart:async';
import 'dart:collection';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../auth/auth_models.dart';
import 'audio_device.dart';
import 'call_controller.dart';
import 'media_transport.dart';
import 'signaling_models.dart';

enum VoiceStatus { idle, starting, waiting, active, failed }

/// Bounded transport orchestration only; codec/RTP/jitter/playout live in C++.
class VoiceController extends ChangeNotifier {
  VoiceController({
    required this.calls,
    required this.audio,
    required this.connect,
    required this.session,
    this.setupTimeout = const Duration(seconds: 12),
  }) {
    calls.addListener(_changed);
  }
  final CallController calls;
  final AudioDevice audio;
  final MediaConnector connect;
  final AccountSession? Function() session;
  final Duration setupTimeout;
  VoiceStatus status = VoiceStatus.idle;
  String? message;
  bool _localMuted = false, systemMuted = false;
  bool get muted => _localMuted || systemMuted;
  bool speaker = false, controlsBusy = false;
  final _duration = Stopwatch();
  Duration get elapsed => _duration.elapsed;
  String? _id;
  String? _consentId, _outgoingConsent, _consentToken;
  int _epoch = 0;
  bool _disposed = false, _ready = false, _received = false, _closing = false;
  bool _sending = false, _playing = false;
  Future<bool>? _permission;
  bool get permissionPending => _permission != null;
  MediaConnection? _connection;
  StreamSubscription<MediaEvent>? _mediaEvents;
  StreamSubscription<AudioEvent>? _audioEvents;
  Timer? _setup, _watchdog, _closeWait;
  DateTime? _lastPacket;
  final _out = Queue<Uint8List>();
  final _in = Queue<Uint8List>();
  void _emit() {
    if (!_disposed) notifyListeners();
  }

  Future<bool> _allowMicrophone() {
    if (_permission != null) return _permission!;
    _permission =
        (() async {
          try {
            return await audio.permission();
          } catch (_) {
            return false;
          }
        })().whenComplete(() {
          _permission = null;
          _emit();
        });
    _emit();
    return _permission!;
  }

  Future<void> dial(String cidn) async {
    if (_disposed || permissionPending) return;
    final current = session();
    if (cidnError(cidn) != null ||
        cidn == current?.profile.cidn ||
        calls.status != SignalingStatus.ready) {
      calls.invite(cidn);
      return;
    }
    if (calls.call != null && !calls.call!.ended) return;
    final allowed = await _allowMicrophone();
    if (_disposed || session()?.token != current?.token) return;
    if (!allowed) {
      calls.showMessage(
        'Microphone permission is required to make a voice call.',
      );
      return;
    }
    _outgoingConsent = cidn;
    _consentToken = current?.token;
    calls.invite(cidn);
  }

  Future<void> accept() async {
    if (_disposed || permissionPending) return;
    final current = calls.call;
    final token = session()?.token;
    if (current == null ||
        !current.incoming ||
        current.phase != CallPhase.ringing) {
      return;
    }
    final allowed = await _allowMicrophone();
    if (_disposed ||
        calls.call?.id != current.id ||
        calls.call?.phase != CallPhase.ringing ||
        session()?.token != token) {
      return;
    }
    if (!allowed) {
      message = 'Microphone permission is required to accept a voice call.';
      calls.end();
      _emit();
      return;
    }
    _consentId = current.id;
    _consentToken = token;
    calls.accept();
  }

  void _changed() {
    if (_disposed) return;
    final call = calls.call;
    final current = session();
    if (call == null || call.ended) {
      _consentId = _outgoingConsent = _consentToken = null;
    } else if (call.phase == CallPhase.ringing) {
      if (!call.incoming &&
          call.peerCidn == _outgoingConsent &&
          current?.token == _consentToken) {
        _consentId = call.id;
        _outgoingConsent = null;
      } else if (call.incoming) {
        _outgoingConsent = null;
      }
    }
    if (call == null ||
        call.ended ||
        current == null ||
        (call.phase != CallPhase.accepted &&
            call.phase != CallPhase.connected)) {
      if (_id != null) _stop();
      return;
    }
    if (_consentId != call.id || _consentToken != current.token) {
      calls.abortAudio('This call was not accepted on this device.');
      return;
    }
    if (_id == call.id) {
      _refresh();
      return;
    }
    _stop();
    _id = call.id;
    final epoch = _epoch;
    _duration.reset();
    status = VoiceStatus.starting;
    message = null;
    _localMuted = systemMuted = speaker = false;
    _emit();
    _setup = Timer(setupTimeout, () {
      if (epoch == _epoch) _fail('setup');
    });
    unawaited(_start(call.id!, current.token, epoch));
  }

  bool _current(int epoch) =>
      !_disposed && !_closing && _epoch == epoch && _id != null;
  Future<void> _start(String id, String token, int epoch) async {
    try {
      final allowed = await _allowMicrophone();
      if (!_current(epoch)) return;
      if (!allowed) {
        _fail('permission');
        return;
      }
      _audioEvents = audio.events.listen(
        (event) {
          if (!_current(epoch) || event.callId != id) return;
          if (event.error != null) {
            _fail('interrupted');
            return;
          }
          if (event.muted != null) {
            systemMute(event.muted!);
            return;
          }
          final packet = event.packet;
          if (!_ready || packet == null) return;
          if (!validVoicePacket(packet)) {
            _fail('audio');
            return;
          }
          if (_out.length == 6) _out.removeFirst();
          _out.add(packet);
          unawaited(_send(epoch));
        },
        onError: (Object _) {
          if (_current(epoch)) _fail('audio');
        },
      );
      final random = Random.secure();
      speaker = await audio
          .start(
            id,
            ssrc: random.nextInt(0xffffffff) + 1,
            sequence: random.nextInt(65536),
            timestamp: random.nextInt(0x100000000),
          )
          .timeout(const Duration(seconds: 5));
      if (!_current(epoch)) {
        await _quiet(() => audio.stop(id));
        return;
      }
      final connection = await connect(token, id);
      if (!_current(epoch)) {
        await _quiet(connection.close);
        return;
      }
      _connection = connection;
      status = VoiceStatus.waiting;
      _emit();
      _mediaEvents = connection.events.listen(
        (event) {
          if (!_current(epoch)) return;
          if (event.packet == null) {
            if (_ready) {
              _fail('network');
              return;
            }
            _ready = true;
            _lastPacket = DateTime.now();
            _watchdog = Timer.periodic(const Duration(seconds: 1), (_) {
              if (_current(epoch) &&
                  DateTime.now().difference(_lastPacket!) >
                      const Duration(seconds: 5)) {
                _fail('network');
              } else if (status == VoiceStatus.active) {
                _emit();
              }
            });
            _refresh();
            return;
          }
          if (!_ready) {
            _fail('network');
            return;
          }
          _lastPacket = DateTime.now();
          if (_in.length == 6) _in.removeFirst();
          _in.add(event.packet!);
          unawaited(_play(epoch));
        },
        onError: (Object _) {
          if (_current(epoch)) _mediaLost();
        },
        onDone: () {
          if (_current(epoch)) _mediaLost();
        },
      );
    } catch (_) {
      if (_current(epoch)) _fail('audio');
    }
  }

  Future<void> _send(int epoch) async {
    if (_sending) return;
    _sending = true;
    try {
      while (_current(epoch) && _out.isNotEmpty && _connection != null) {
        await _connection!.send(_out.removeFirst());
      }
    } catch (_) {
      if (_current(epoch)) _fail('network');
    } finally {
      if (epoch == _epoch) _sending = false;
    }
  }

  Future<void> _play(int epoch) async {
    if (_playing) return;
    _playing = true;
    try {
      while (_current(epoch) && _in.isNotEmpty) {
        final accepted = await audio
            .receive(_id!, _in.removeFirst())
            .timeout(const Duration(seconds: 2));
        if (!_current(epoch)) return;
        if (accepted) {
          _received = true;
          _refresh();
        }
      }
    } catch (_) {
      if (_current(epoch)) _fail('audio');
    } finally {
      if (epoch == _epoch) _playing = false;
    }
  }

  void _refresh() {
    if (_id == null || _closing) return;
    final active =
        _ready && _received && calls.call?.phase == CallPhase.connected;
    final next = active
        ? VoiceStatus.active
        : status == VoiceStatus.starting
        ? VoiceStatus.starting
        : VoiceStatus.waiting;
    if (active) {
      if (!_duration.isRunning) _duration.start();
      _setup?.cancel();
      _setup = null;
    }
    if (status != next) {
      status = next;
      _emit();
    }
  }

  void systemSpeaker(bool value) {
    if (!_disposed && speaker != value) {
      speaker = value;
      _emit();
    }
  }

  void systemMute(bool value) {
    if (!_disposed && systemMuted != value) {
      systemMuted = value;
      if (value) _out.clear();
      _emit();
    }
  }

  Future<void> toggleMute() async {
    if (_id == null || controlsBusy || status != VoiceStatus.active) return;
    final epoch = _epoch, id = _id!;
    final value = !muted;
    controlsBusy = true;
    _emit();
    try {
      if (await audio.mute(id, value).timeout(const Duration(seconds: 2)) &&
          _current(epoch)) {
        _localMuted = value;
        if (value) _out.clear();
      }
    } catch (_) {
      if (_current(epoch)) _fail('audio');
    } finally {
      if (_current(epoch)) {
        controlsBusy = false;
        _emit();
      }
    }
  }

  Future<void> toggleSpeaker() async {
    if (_id == null || controlsBusy || status != VoiceStatus.active) return;
    final epoch = _epoch, id = _id!;
    controlsBusy = true;
    _emit();
    try {
      final actual = await audio
          .speaker(id, !speaker)
          .timeout(const Duration(seconds: 2));
      if (_current(epoch)) speaker = actual;
    } catch (_) {
      if (_current(epoch)) message = 'Could not change the audio route.';
    } finally {
      if (_current(epoch)) {
        controlsBusy = false;
        _emit();
      }
    }
  }

  // Separate TCP streams can deliver media EOF before the final signaling
  // snapshot. Stop capture immediately, then briefly await that authoritative end.
  void _mediaLost() {
    if (_closing || _id == null) return;
    final id = _id!;
    _closing = true;
    final epoch = ++_epoch;
    _setup?.cancel();
    _watchdog?.cancel();
    if (_audioEvents != null) unawaited(_audioEvents!.cancel());
    _audioEvents = null;
    if (_mediaEvents != null) unawaited(_mediaEvents!.cancel());
    _mediaEvents = null;
    final connection = _connection;
    _connection = null;
    if (connection != null) unawaited(_quiet(connection.close));
    unawaited(_quiet(() => audio.stop(id)));
    _in.clear();
    _out.clear();
    status = VoiceStatus.waiting;
    _emit();
    _closeWait = Timer(const Duration(milliseconds: 500), () {
      if (!_disposed && _epoch == epoch && _id == id) _fail('network');
    });
  }

  void _stop() {
    _duration.stop();
    _epoch++;
    _closing = false;
    _closeWait?.cancel();
    _closeWait = null;
    final id = _id;
    _id = null;
    _setup?.cancel();
    _setup = null;
    _watchdog?.cancel();
    _watchdog = null;
    if (_audioEvents != null) unawaited(_audioEvents!.cancel());
    _audioEvents = null;
    if (_mediaEvents != null) unawaited(_mediaEvents!.cancel());
    _mediaEvents = null;
    final connection = _connection;
    _connection = null;
    if (connection != null) unawaited(_quiet(connection.close));
    if (id != null) unawaited(_quiet(() => audio.stop(id)));
    _out.clear();
    _in.clear();
    _ready = _received = _sending = _playing = false;
    _localMuted = systemMuted = speaker = controlsBusy = false;
    if (status != VoiceStatus.failed) status = VoiceStatus.idle;
    _emit();
  }

  void _fail(String code) {
    _stop();
    message = switch (code) {
      'permission' => 'Microphone permission is required for voice calls.',
      'interrupted' => 'Audio was interrupted. Please call again.',
      'network' => 'The voice connection was lost. Please call again.',
      _ =>
        'Voice audio could not start. Check microphone access and try again.',
    };
    status = VoiceStatus.failed;
    calls.abortAudio(message!);
    _emit();
  }

  Future<void> _quiet(Future<void> Function() action) async {
    try {
      await action();
    } catch (_) {
      /* Cleanup must not restore authority or leak errors/audio. */
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _consentId = _outgoingConsent = _consentToken = null;
    calls.removeListener(_changed);
    _stop();
    audio.dispose();
    super.dispose();
  }
}
