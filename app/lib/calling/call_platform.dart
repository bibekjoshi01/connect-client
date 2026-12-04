import 'dart:async';

import 'package:flutter/services.dart';

import 'dart:io';

import '../auth/auth_api.dart';
import '../auth/auth_models.dart';
import 'call_controller.dart';
import 'signaling_models.dart';
import 'voice_controller.dart';

/// Android owns OS call presentation. Push actions are hints; only a matching
/// authenticated ringing snapshot can turn a notification Answer into consent.
class CallPlatform {
  CallPlatform({MethodChannel? channel, bool? enabled})
    : _channel = channel ?? const MethodChannel('connect/call_system'),
      enabled = enabled ?? Platform.isAndroid;
  final bool enabled;
  final MethodChannel _channel;
  CallController? _calls;
  VoiceController? _voice;
  Map<String, dynamic>? _pending;
  DateTime? _pendingUntil;
  String? _lastUpdate, _token, _presented;
  AccountSession? _session;
  AuthApi? _api;
  int? _syncEpoch;
  Timer? _registrationTimer;
  Completer<String?>? _registration;
  void Function(bool)? onForeground;
  int _epoch = 0;
  bool _disposed = false, _foreground = true, _idleCleared = false;
  void bind(CallController calls, VoiceController voice) {
    _calls = calls;
    _voice = voice;
    if (!enabled) return;
    _channel.setMethodCallHandler((event) async {
      if (event.method == 'actionAvailable') {
        await _takeAction();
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
        _pendingUntil = DateTime.now().add(const Duration(seconds: 35));
        _pending = value;
        processAction();
      }
    } catch (_) {
      /* Host-only tests have no Android call presenter. */
    }
  }

  void processAction() {
    if (_disposed) return;
    if (_pendingUntil?.isBefore(DateTime.now()) == true) _pending = null;
    final call = _calls?.call, action = _pending;
    if (call == null || action == null || action['call_id'] != call.id) return;
    if (call.ended) {
      _pending = null;
      return;
    }
    if (action['action'] == 'answer' && (!_foreground || _calls!.busy)) return;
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
          'Android could not start the call. Check call permissions and try again.',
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
    processAction();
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
        '${call.id}:${call.version}:${call.phase}:${_voice?.status}:${_calls?.ending}';
    if (key == _lastUpdate) return;
    _lastUpdate = key;
    unawaited(
      _quiet(
        () => _channel.invokeMethod<void>('update', {
          'call_id': call.id,
          'username': call.peerUsername,
          'cidn': call.peerCidn,
          'incoming': call.incoming,
          'state': _calls?.ending == true ? 'ended' : call.phase.name,
          'audio_active': _voice?.status == VoiceStatus.active,
          'deadline_ms':
              call.deadline?.millisecondsSinceEpoch ??
              DateTime.now().millisecondsSinceEpoch + 30000,
        }),
      ),
    );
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
    _syncEpoch = null;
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
      _token = current?.token;
      _invalidateRegistration();
      _idleCleared = false;
      if (current == null) {
        _pending = null;
        _endPresentation();
        unawaited(_quiet(() => _channel.invokeMethod<void>('verifiedIdle')));
      }
    }
    if (current == null ||
        _registered == current.token ||
        _syncEpoch == _epoch) {
      return;
    }
    final epoch = _epoch;
    _syncEpoch = epoch;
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
      if (_disposed || epoch != _epoch || push == null || push.isEmpty) return;
      await api.registerPush(current.token, push);
      if (!_disposed && epoch == _epoch) _registered = current.token;
    } catch (_) {
      // Retry only idempotent registration on the next foreground/session check.
    } finally {
      if (epoch == _epoch) {
        _registrationTimer?.cancel();
        _registrationTimer = null;
        _registration = null;
        _syncEpoch = null;
      }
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
      return map ?? {};
    } catch (_) {
      return {};
    }
  }

  Future<void> fullScreenSettings() =>
      _quiet(() => _channel.invokeMethod<void>('fullScreenSettings'));
  Future<void> settings() =>
      _quiet(() => _channel.invokeMethod<void>('notificationSettings'));
  Future<void> _quiet(Future<void> Function() action) async {
    try {
      await action();
    } catch (_) {}
  }

  void dispose() {
    _endPresentation();
    _disposed = true;
    _invalidateRegistration();
    _pending = null;
    _token = null;
    if (enabled) _channel.setMethodCallHandler(null);
  }
}
