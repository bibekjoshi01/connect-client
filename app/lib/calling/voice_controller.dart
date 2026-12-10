import 'dart:async';
import 'dart:collection';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../auth/auth_models.dart';
import 'audio_device.dart';
import 'call_quality.dart';
import 'call_controller.dart';
import 'media_transport.dart';
import 'signaling_models.dart';

enum VoiceStatus { idle, starting, waiting, active, reconnecting, failed }

/// Bounded transport orchestration only; codec/RTP/jitter/playout live in C++.
class VoiceController extends ChangeNotifier {
  VoiceController({
    required this.calls,
    required this.audio,
    required this.connect,
    required this.session,
    required this.origin,
    this.setupTimeout = const Duration(seconds: 12),
    this.resumeTimeout = const Duration(seconds: 8),
  }) {
    calls.addListener(_changed);
  }
  final CallController calls;
  final AudioDevice audio;
  final MediaConnector connect;
  final AccountSession? Function() session;
  final String origin;
  AudioSecurity? security;
  CallQuality? _quality;
  String? _qualityCall;
  CallQuality? qualityFor(String? id) => _qualityCall == id ? _quality : null;
  CallAudioContext? _securityContext;
  String? _securityCall;
  final Duration setupTimeout, resumeTimeout;
  VoiceStatus status = VoiceStatus.idle;
  String? message;
  bool _localMuted = false, systemMuted = false;
  bool get muted => _localMuted || systemMuted;
  bool speaker = false, controlsBusy = false;
  final _duration = Stopwatch();
  Duration get elapsed => _duration.elapsed;
  bool _resuming = false;
  bool _resumeMute = false, _resumeSpeaker = false;
  String? _durationCall;
  int _resumeAttempts = 0;
  Timer? _resumeDeadline, _retry;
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

  Future<bool> requestMicrophone() {
    if (_disposed) return Future.value(false);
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
    final allowed = await requestMicrophone();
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
    if (_disposed || permissionPending || calls.ending) return;
    final current = calls.call;
    final token = session()?.token;
    if (current == null ||
        !current.incoming ||
        current.phase != CallPhase.ringing) {
      return;
    }
    final allowed = await requestMicrophone();
    if (_disposed ||
        calls.call?.id != current.id ||
        calls.call?.phase != CallPhase.ringing ||
        calls.ending ||
        session()?.token != token) {
      return;
    }
    if (!allowed) {
      calls.showMessage('Allow microphone access to answer.');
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
    if (current == null ||
        call == null ||
        (!call.ended && call.id != _securityCall)) {
      security = null;
      _securityContext = null;
      _securityCall = call?.id;
    }
    if (call == null || call.ended || calls.ending) {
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
        calls.ending ||
        current == null ||
        (call.phase != CallPhase.accepted &&
            call.phase != CallPhase.connected)) {
      _clearResume();
      if (_id != null || status == VoiceStatus.reconnecting) _stop();
      return;
    }
    if (_consentId != call.id || _consentToken != current.token) {
      calls.abortAudio('This call was not accepted on this device.');
      return;
    }
    if (calls.recovering) {
      _beginRecovery();
      return;
    }
    if (_resuming && _id == null) {
      _retryMedia();
      return;
    }
    if (_id == call.id) {
      _refresh();
      return;
    }
    _stop();
    _id = call.id;
    final epoch = _epoch;
    if (_durationCall != call.id) {
      security = null;
      _durationCall = call.id;
      _duration.reset();
    }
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
    var openingMedia = false;
    try {
      final account = session()!;
      final call = calls.call!;
      _securityContext = CallAudioContext(
        origin: origin,
        accountId: account.profile.accountId,
        localCidn: account.profile.cidn,
        peerCidn: call.peerCidn,
        incoming: call.incoming,
      );
      final allowed = await requestMicrophone();
      if (!_current(epoch)) return;
      if (!allowed) {
        _fail('permission');
        return;
      }
      _audioEvents = audio.events.listen(
        (event) {
          if (!_current(epoch) || event.callId != id) return;
          if (event.error != null) {
            _fail(switch (event.error) {
              'security' => 'security',
              'audio_start' => 'audio',
              _ => 'interrupted',
            });
            return;
          }
          if (event.security != null) {
            security = event.security;
            if (security!.changed) {
              _fail('key_changed');
            } else {
              _refresh();
              _emit();
            }
            return;
          }
          if (event.muted != null) {
            systemMute(event.muted!);
            return;
          }
          if (event.mediaReceived) {
            _lastPacket = DateTime.now();
            _received = true;
            _refresh();
            return;
          }
          if (event.quality != null) {
            _qualityCall = id;
            _quality = event.quality;
            return;
          }
          final packet = event.packet;
          if (!_ready || packet == null) return;
          if (!validVoicePacket(packet)) {
            _fail('audio');
            return;
          }
          if (_out.length >= 16) {
            debugPrint('ConnectCalls media send queue full');
            _fail('network');
            return;
          }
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
            context: _securityContext!,
          )
          .timeout(const Duration(seconds: 5));
      if (!_current(epoch)) {
        await _quiet(() => audio.stop(id));
        return;
      }
      if (_resuming) {
        _localMuted = _resumeMute;
        if (_resumeMute) await audio.mute(id, true);
        if (_resumeSpeaker) speaker = await audio.speaker(id, true);
      }
      if (!_current(epoch)) {
        await _quiet(() => audio.stop(id));
        return;
      }
      openingMedia = true;
      final connection = await connect(token, id);
      if (!_current(epoch)) {
        await _quiet(connection.close);
        return;
      }
      _connection = connection;
      status = _resuming ? VoiceStatus.reconnecting : VoiceStatus.waiting;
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
            unawaited(
              audio.transportReady(id, iceConfig: event.iceConfig).catchError((
                Object error,
              ) {
                if (_current(epoch)) {
                  _fail(
                    error is PlatformException && error.code == 'audio_start'
                        ? 'audio'
                        : 'security',
                  );
                }
              }),
            );
            _lastPacket = DateTime.now();
            _watchdog = Timer.periodic(const Duration(seconds: 1), (_) {
              if (_current(epoch) &&
                  DateTime.now().difference(_lastPacket!) >
                      const Duration(seconds: 5)) {
                _mediaLost('no_audio');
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
          if (_in.length >= 16) {
            debugPrint('ConnectCalls media receive queue full');
            _fail('network');
            return;
          }
          _in.add(event.packet!);
          unawaited(_play(epoch));
        },
        onError: (Object _) {
          if (_current(epoch)) _mediaLost('relay_read');
        },
        onDone: () {
          if (_current(epoch)) _mediaLost('relay_closed');
        },
      );
    } catch (error) {
      if (_current(epoch)) {
        if (_resuming && openingMedia) {
          _stop();
          _retryMedia();
        } else {
          _fail(
            openingMedia
                ? 'media_open'
                : error is PlatformException && error.code == 'permission'
                ? 'permission'
                : 'audio',
          );
        }
      }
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
      if (_current(epoch)) _mediaLost('relay_write');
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
          _lastPacket = DateTime.now();
          _received = true;
          _refresh();
        }
      }
    } catch (error) {
      if (_current(epoch)) {
        _fail(
          error is PlatformException && error.code == 'security'
              ? 'security'
              : 'audio',
        );
      }
    } finally {
      if (epoch == _epoch) _playing = false;
    }
  }

  void _refresh() {
    if (_id == null || _closing) return;
    final active =
        _ready &&
        _received &&
        security != null &&
        !security!.changed &&
        !calls.recovering &&
        calls.call?.phase == CallPhase.connected;
    final next = active
        ? VoiceStatus.active
        : status == VoiceStatus.starting
        ? VoiceStatus.starting
        : VoiceStatus.waiting;
    if (active) {
      _clearResume();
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

  Future<void> verifyPeer(AudioSecurity expected) async {
    final identity = security, context = _securityContext, id = calls.call?.id;
    if (!identical(identity, expected)) {
      throw StateError('Call identity changed during verification');
    }
    if (identity == null || context == null || id == null || controlsBusy) {
      throw StateError('Peer verification is unavailable');
    }
    if (!identity.changed &&
        (identity.comparison == null || status != VoiceStatus.active)) {
      throw StateError(
        'Emoji verification requires the active secure connection',
      );
    }
    controlsBusy = true;
    _emit();
    try {
      await audio.verifyPeer(
        id,
        context,
        identity.peer,
        replace: identity.changed,
        comparison: identity.comparison,
      );
      if (!_disposed && identical(security, identity)) {
        security = AudioSecurity(
          local: identity.local,
          peer: identity.peer,
          verified: true,
          changed: identity.changed,
          comparison: identity.comparison,
          compared: !identity.changed,
        );
      }
    } finally {
      controlsBusy = false;
      _emit();
    }
  }

  void systemMute(bool value) {
    if (!_disposed && systemMuted != value) {
      systemMuted = value;
      // Already encrypted TLS bytes must remain ordered, including across mute.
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
        // Already encrypted TLS bytes must remain ordered, including across mute.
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
  void _mediaLost(String reason) {
    if (_closing || _id == null) return;
    debugPrint('ConnectCalls media lost: $reason');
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
      if (!_disposed && _epoch == epoch && _id == id) {
        if (calls.call?.phase == CallPhase.connected) {
          if (_resuming) {
            _stop();
            _retryMedia();
          } else {
            _beginRecovery();
          }
        } else {
          _fail('network');
        }
      }
    });
  }

  void _clearResume() {
    _resuming = false;
    _resumeDeadline?.cancel();
    _resumeDeadline = null;
    _retry?.cancel();
    _retry = null;
  }

  void _beginRecovery() {
    if (_disposed || _resuming) return;
    _resuming = true;
    _resumeAttempts = 0;
    _resumeMute = _localMuted;
    _resumeSpeaker = speaker;
    _resumeDeadline = Timer(resumeTimeout, () => _fail('network'));
    _stop();
    status = VoiceStatus.reconnecting;
    _emit();
    _retryMedia();
  }

  void _retryMedia() {
    if (_disposed || !_resuming || _id != null || _retry != null) return;
    status = VoiceStatus.reconnecting;
    if (calls.recovering || calls.status != SignalingStatus.ready) {
      _emit();
      return;
    }
    if (_resumeAttempts >= 3) {
      _fail('network');
      return;
    }
    _retry = Timer(Duration(milliseconds: 300 * ++_resumeAttempts), () {
      _retry = null;
      final call = calls.call, current = session();
      if (!_resuming ||
          _disposed ||
          current == null ||
          call?.id != _consentId ||
          current.token != _consentToken) {
        return;
      }
      if (calls.recovering || calls.status != SignalingStatus.ready) return;
      _id = call!.id;
      final epoch = _epoch;
      unawaited(_start(call.id!, current.token, epoch));
    });
    _emit();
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
    if (_resuming) security = null;
    _localMuted = systemMuted = speaker = controlsBusy = false;
    if (status != VoiceStatus.failed) {
      status = _resuming ? VoiceStatus.reconnecting : VoiceStatus.idle;
    }
    _emit();
  }

  void _fail(String code) {
    debugPrint('ConnectCalls voice failed: $code');
    _clearResume();
    _stop();
    message = switch (code) {
      'permission' => 'Microphone permission is required for voice calls.',
      'interrupted' => 'Audio was interrupted. Please call again.',
      'network' => 'The voice connection was lost. Please call again.',
      'media_open' =>
        'Could not connect to the voice service. Please try again.',
      'setup' => 'The call took too long to connect. Please try again.',
      'key_changed' => 'This person’s security key changed. Review their device emojis before calling again.',
      'security' => 'The secure connection could not be verified. No unencrypted fallback was used.',
      _ => 'Could not start call audio on this phone. Please try again.',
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
    _clearResume();
    _stop();
    audio.dispose();
    super.dispose();
  }
}
