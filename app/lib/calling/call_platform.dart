import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';

import 'dart:io';

import '../auth/auth_api.dart';
import '../auth/auth_models.dart';
import 'call_controller.dart';
import 'signaling_models.dart';
import 'voice_controller.dart';

/// Android owns OS call presentation. Push actions are hints; only a matching
/// authenticated ringing snapshot can turn a notification Answer into consent.
enum PushRegistrationState {
  unavailable,
  signedOut,
  registering,
  ready,
  failed,
}

class CallPlatform extends ChangeNotifier {
  CallPlatform({
    MethodChannel? channel,
    bool? enabled,
    this.retryDelay = const Duration(seconds: 2),
  }) : _channel = channel ?? const MethodChannel('connect/call_system'),
       enabled = enabled ?? Platform.isAndroid;
  final bool enabled;
  final Duration retryDelay;
  PushRegistrationState registrationState = PushRegistrationState.signedOut;
  String? registrationError;
  Timer? _retry;
  int _retryCount = 0;
  bool _syncing = false;
  void _registrationState(PushRegistrationState state, [String? error]) {
    if (registrationState != state) {
      debugPrint('ConnectCalls push registration: ${state.name}');
    }
    registrationState = state;
    registrationError = error;
    if (!_disposed) notifyListeners();
  }

  final MethodChannel _channel;
  CallController? _calls;
  VoiceController? _voice;
  String? Function(String)? _contactName;
  Map<String, dynamic>? _pending;
  DateTime? _pendingUntil;
  String? _notificationEnd, _readyScreen;
  Timer? _notificationEndTimer;
  bool get notificationEndPending => _notificationEnd != null;
  String? _lastUpdate, _token, _presented;
  AccountSession? _session;
  AuthApi? _api;
  Timer? _registrationTimer;
  Completer<String?>? _registration;
  void Function(bool)? onForeground;
  int _epoch = 0;
  bool _disposed = false, _foreground = true, _idleCleared = false;
  String? _lastSoundUpdate, _pendingSoundKey;
  CallPhase? _soundPhase;
  int _soundSerial = 0;
  void bind(
    CallController calls,
    VoiceController voice, {
    String? Function(String)? contactName,
  }) {
    _calls = calls;
    _voice = voice;
    _contactName = contactName;
    if (!enabled) return;
    _channel.setMethodCallHandler((event) async {
      if (event.method == 'actionAvailable') {
        await _takeAction();
      } else if (event.method == 'incomingLookupAvailable') {
        await _lookupCaller();
      } else if (event.method == 'route') {
        final args = event.arguments;
        if (args is Map &&
            args['call_id'] == calls.call?.id &&
            args['speaker'] is bool) {
          voice.systemSpeaker(args['speaker'] as bool);
        }
      } else if (event.method == 'pushTokenChanged') {
        _invalidateRegistration();
        final api = _api;
        if (api != null) unawaited(session(_session, api));
      } else if (event.method == 'foreground' && event.arguments is bool) {
        onForeground?.call(event.arguments as bool);
      }
    });
    unawaited(_takeAction());
    unawaited(_lookupCaller());
  }

  String _callerName(CallSnapshot call) =>
      _contactName?.call(call.peerCidn) ?? call.peerUsername;

  Future<void> _lookupCaller() async {
    try {
      final hint = await _channel.invokeMapMethod<String, dynamic>(
        'incomingLookup',
      );
      final id = hint?['call_id'];
      final until = hint?['until_ms'];
      if (_disposed || id is! String || !validSignalId(id) || until is! int) {
        return;
      }
      final remaining = until - DateTime.now().millisecondsSinceEpoch;
      if (remaining <= 0 || remaining > 2000) return;
      final call = await _calls!.lookupIncoming(
        id,
        Duration(milliseconds: remaining),
      );
      if (_disposed || call == null) return;
      await _channel.invokeMethod<void>('incomingCallerDetails', {
        'call_id': id,
        'display_name': _callerName(call),
        'cidn': call.peerCidn,
      });
    } catch (_) {
      // The native deadline preserves a generic alert if lookup fails.
    }
  }

  Future<void> _takeAction() async {
    try {
      final value = await _channel.invokeMapMethod<String, dynamic>('action');
      if (_disposed || value == null) return;
      if (validSignalId(value['call_id']) &&
          {
            'answer',
            'end',
            'open',
            'platform_error',
          }.contains(value['action'])) {
        final wakeUntil =
            int.tryParse(value['wake_until_ms'] as String? ?? '') ?? 0;
        if (value['action'] == 'end' && wakeUntil > 0) {
          final id = value['call_id'] as String;
          final remaining = wakeUntil - DateTime.now().millisecondsSinceEpoch;
          if (remaining <= 0 || remaining > 8000 || _notificationEnd != null) {
            return;
          }
          _notificationEnd = id;
          _notificationEndTimer = Timer(
            Duration(milliseconds: remaining),
            _finishNotificationEnd,
          );
          _pending = value;
          _pendingUntil = DateTime.fromMillisecondsSinceEpoch(wakeUntil);
          _calls!.setNotificationWake(id);
          processAction();
          return;
        }
        final previous = _pending;
        // The full-screen/content "open" intent can follow an explicit Answer.
        // Preserve consent until fresh signaling can act on it; End still wins.
        if (previous?['call_id'] != value['call_id'] ||
            _actionPriority(value['action']) >=
                _actionPriority(previous?['action'])) {
          _pendingUntil = DateTime.now().add(const Duration(seconds: 35));
          _pending = value;
        }
        processAction();
      }
    } catch (_) {
      /* Host-only tests have no Android call presenter. */
    }
  }

  int _actionPriority(Object? action) => switch (action) {
    'end' || 'platform_error' => 3,
    'answer' => 2,
    _ => 1,
  };

  void _finishNotificationEnd() {
    final id = _notificationEnd;
    if (id == null) return;
    _notificationEnd = null;
    _notificationEndTimer?.cancel();
    if (_pending?['call_id'] == id) _pending = null;
    _calls!.setNotificationWake(null);
    unawaited(
      _quiet(() => _channel.invokeMethod<void>('notificationEndFinished', id)),
    );
  }

  void callScreenReady(String id) {
    if (!enabled || _disposed || _readyScreen == id) return;
    _readyScreen = id;
    unawaited(_quiet(() => _channel.invokeMethod<void>('callScreenReady', id)));
  }

  void processAction() {
    if (_disposed) return;
    if (_pendingUntil?.isBefore(DateTime.now()) == true) _pending = null;
    final call = _calls?.call, action = _pending;
    if (call == null) return;
    if (call.id == _notificationEnd &&
        call.ended &&
        _calls!.hasCurrentCallSnapshot) {
      _finishNotificationEnd();
      return;
    }
    if (action == null || action['call_id'] != call.id) return;
    if ((action['action'] == 'answer' || action['action'] == 'end') &&
        !_calls!.hasCurrentCallSnapshot) {
      return;
    }
    if (call.ended) {
      _pending = null;
      return;
    }
    if (action['action'] == 'answer' &&
        (!_foreground || _calls!.busy || _voice!.permissionPending)) {
      return;
    }
    _pending = null;
    switch (action['action']) {
      case 'answer':
        if (call.incoming && call.phase == CallPhase.ringing) {
          unawaited(_voice!.accept());
        }
      case 'end':
        _calls!.end();
      case 'platform_error':
        _calls!.abortAudio(
          'Android could not start the call. Please try again.',
        );
    }
  }

  void setForeground(bool value) {
    _foreground = value;
    if (value) {
      unawaited(_takeAction());
      processAction();
    }
  }

  void update() {
    if (_disposed || !enabled) return;
    // Headless notification actions use signaling without presenting restored
    // incoming calls or starting handset audio.
    final headlessAction = !_foreground && notificationEndPending;
    processAction();
    if (headlessAction) return;
    _updateSounds();
    final call = _calls?.call;
    if (call?.id == null) {
      _endPresentation();
      if (_calls?.status == SignalingStatus.ready && !_idleCleared) {
        _idleCleared = true;
        unawaited(_quiet(() => _channel.invokeMethod<void>('verifiedIdle')));
      }
      return;
    }
    _idleCleared = false;
    _presented = call!.id;
    final key =
        '${call.id}:${call.version}:${call.phase}:${_voice?.status}:${_calls?.ending}:${_callerName(call)}';
    if (key == _lastUpdate) return;
    _lastUpdate = key;
    unawaited(
      _quiet(
        () => _channel.invokeMethod<void>('update', {
          'call_id': call.id,
          'username': call.peerUsername,
          'display_name': _callerName(call),
          'cidn': call.peerCidn,
          'incoming': call.incoming,
          'state': _calls?.ending == true ? 'ended' : call.phase.name,
          'audio_active': _voice?.status == VoiceStatus.active,
          'alerted': call.alerted == true,
          if (call.alertToken != null) 'alert_token': call.alertToken,
          'deadline_ms':
              call.deadline?.millisecondsSinceEpoch ??
              DateTime.now().millisecondsSinceEpoch + 30000,
        }),
      ),
    );
  }

  void _updateSounds() {
    final call = _calls?.call;
    if (call == null) {
      _pendingSoundKey = null;
      _soundPhase = null;
      if (_lastSoundUpdate == null) return;
      _lastSoundUpdate = null;
      unawaited(
        _quiet(
          () => _channel.invokeMethod<void>('soundState', {'phase': 'idle'}),
        ),
      );
      return;
    }
    if ((call.phase == CallPhase.inviting &&
            _soundPhase != CallPhase.inviting) ||
        (call.id == null && _pendingSoundKey == null)) {
      _pendingSoundKey = 'pending-${++_soundSerial}';
    }
    _soundPhase = call.phase;
    final key = call.id ?? _pendingSoundKey;
    if (key == null) return;
    final reconnecting =
        _calls!.recovering || _voice?.status == VoiceStatus.reconnecting;
    final active = _voice?.status == VoiceStatus.active;
    final failed = _voice?.status == VoiceStatus.failed;
    final ending = _calls!.ending;
    final update =
        '$key:${call.phase}:${call.incoming}:${call.alerted}:$active:$reconnecting:$failed:$ending:${call.reason}';
    if (update == _lastSoundUpdate) return;
    _lastSoundUpdate = update;
    unawaited(
      _quiet(
        () => _channel.invokeMethod<void>('soundState', {
          'key': key,
          'phase': call.phase.name,
          'incoming': call.incoming,
          'alerted': call.alerted == true,
          'audio_active': active,
          'reconnecting': reconnecting,
          'ending': ending,
          'failed': failed,
          'reason': call.reason,
          'deadline_ms': call.deadline?.millisecondsSinceEpoch,
        }),
      ),
    );
  }

  void _clearSounds() {
    _lastSoundUpdate = _pendingSoundKey = null;
    _soundPhase = null;
    unawaited(_quiet(() => _channel.invokeMethod<void>('clearSounds')));
  }

  void _endPresentation() {
    final id = _presented;
    _presented = _lastUpdate = null;
    if (id != null) {
      unawaited(
        _quiet(
          () => _channel.invokeMethod<void>('update', {
            'call_id': id,
            'state': 'ended',
          }),
        ),
      );
    }
  }

  String? _registered;
  void _invalidateRegistration() {
    _epoch++;
    _registered = null;
    _retry?.cancel();
    _retry = null;
    _retryCount = 0;
    _registrationTimer?.cancel();
    _registrationTimer = null;
    final pending = _registration;
    _registration = null;
    if (pending != null && !pending.isCompleted) pending.complete(null);
  }

  Future<bool> isForeground() async {
    if (!enabled) return true;
    try {
      return await _channel.invokeMethod<bool>('initialize') == true;
    } catch (_) {
      return true;
    }
  }

  Future<void> session(AccountSession? current, AuthApi api) async {
    if (_disposed || !enabled) return;
    _session = current;
    _api = api;
    if (current?.token != _token) {
      if (_token != null) {
        _pending = null;
        _finishNotificationEnd();
      }
      _clearSounds();
      _token = current?.token;
      _invalidateRegistration();
      _idleCleared = false;
      if (current == null) {
        if (!notificationEndPending) _pending = null;
        _endPresentation();
        unawaited(_quiet(() => _channel.invokeMethod<void>('verifiedIdle')));
        _registrationState(PushRegistrationState.signedOut);
      }
    }
    // Serialize writes even across token rotation. A delayed older PUT must not
    // overwrite a newer device address on the same live account session.
    if (current == null ||
        _registered == current.token ||
        _syncing ||
        _retry != null ||
        _retryCount >= 5) {
      return;
    }
    final epoch = _epoch;
    _syncing = true;
    _registrationState(PushRegistrationState.registering);
    final reply = Completer<String?>();
    _registration = reply;
    _registrationTimer = Timer(const Duration(seconds: 10), () {
      if (!reply.isCompleted) reply.complete(null);
    });
    unawaited(() async {
      try {
        final value = await _channel.invokeMethod<String>('pushToken');
        if (!reply.isCompleted) reply.complete(value);
      } catch (_) {
        if (!reply.isCompleted) reply.complete(null);
      }
    }());
    try {
      final push = await reply.future;
      if (_disposed || epoch != _epoch) return;
      if (push == null || push.isEmpty) {
        final flags = await _channel.invokeMapMethod<String, bool>(
          'capabilities',
        );
        if (_disposed || epoch != _epoch) return;
        if (flags?['push'] == false) {
          _registrationState(
            PushRegistrationState.unavailable,
            'configuration',
          );
          return;
        }
        throw const AuthFailure('push_unavailable');
      }
      await api.registerPush(current.token, push);
      if (!_disposed && epoch == _epoch) {
        _registered = current.token;
        _retryCount = 0;
        _registrationState(PushRegistrationState.ready);
      }
    } catch (error) {
      if (!_disposed && epoch == _epoch) {
        final code =
            error is AuthFailure &&
                {
                  'unauthorized',
                  'network',
                  'timeout',
                  'rate_limited',
                }.contains(error.code)
            ? error.code
            : 'unavailable';
        _registrationState(PushRegistrationState.failed, code);
        if (code != 'unauthorized') {
          _retryCount++;
          if (_retryCount < 5) {
            final seconds = error is AuthFailure && error.retryAfter != null
                ? error.retryAfter!
                : 0;
            final delay = Duration(
              milliseconds:
                  (retryDelay.inMilliseconds * (1 << (_retryCount - 1))).clamp(
                    1,
                    30000,
                  ),
            );
            _retry = Timer(
              seconds > 0 ? Duration(seconds: seconds) : delay,
              () {
                _retry = null;
                if (!_disposed &&
                    epoch == _epoch &&
                    _session != null &&
                    _api != null) {
                  unawaited(session(_session, _api!));
                }
              },
            );
          }
        }
      }
    } finally {
      _registrationTimer?.cancel();
      _registrationTimer = null;
      _registration = null;
      _syncing = false;
      if (!_disposed && epoch != _epoch && _session != null && _api != null) {
        unawaited(session(_session, _api!));
      }
    }
  }

  Future<void> retryRegistration() async {
    if (_disposed || !enabled || _session == null || _api == null) return;
    _invalidateRegistration();
    await session(_session, _api!);
  }

  Future<Map<String, int>> deliveryDiagnostics() async {
    if (!enabled) return {};
    try {
      return await _channel.invokeMapMethod<String, int>('pushDiagnostics') ??
          {};
    } catch (_) {
      return {};
    }
  }

  Future<bool> enableNotifications() async {
    if (!enabled) return false;
    try {
      return await _channel.invokeMethod<bool>('notificationPermission') ==
          true;
    } catch (_) {
      return false;
    }
  }

  Future<Map<String, bool>> capabilities() async {
    if (!enabled) return {};
    try {
      final map = await _channel.invokeMapMethod<String, bool>('capabilities');
      return {
        ...?map,
        'registered': registrationState == PushRegistrationState.ready,
        'registering': registrationState == PushRegistrationState.registering,
        'registration_failed':
            registrationState == PushRegistrationState.failed,
      };
    } catch (_) {
      return {};
    }
  }

  Future<void> fullScreenSettings() =>
      _quiet(() => _channel.invokeMethod<void>('fullScreenSettings'));
  Future<void> settings() =>
      _quiet(() => _channel.invokeMethod<void>('notificationSettings'));
  Future<void> appSettings() =>
      _quiet(() => _channel.invokeMethod<void>('appSettings'));
  Future<bool> enableMicrophone() async =>
      enabled && (await _voice?.requestMicrophone() == true);
  Future<void> ringtoneSettings() =>
      _quiet(() => _channel.invokeMethod<void>('ringtoneSettings'));
  Future<Map<String, bool>> soundSettings() async {
    if (!enabled) return {};
    try {
      return await _channel.invokeMapMethod<String, bool>('soundSettings') ??
          {};
    } catch (_) {
      return {};
    }
  }

  Future<bool> setSoundSetting(String name, bool value) async {
    if (!enabled || !{'keypad_tones', 'call_sounds'}.contains(name)) {
      return false;
    }
    try {
      return await _channel.invokeMethod<bool>('setSoundSetting', {
            'name': name,
            'enabled': value,
          }) ==
          true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _quiet(Future<void> Function() action) async {
    try {
      await action();
    } catch (_) {}
  }

  @override
  void dispose() {
    if (enabled) _clearSounds();
    _endPresentation();
    _disposed = true;
    _notificationEndTimer?.cancel();
    _invalidateRegistration();
    _pending = null;
    _token = null;
    if (enabled) _channel.setMethodCallHandler(null);
    super.dispose();
  }
}
