import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../auth/auth_models.dart';

const maxRecents = 200;

/// One finished call kept only on this device. Never sent to the server.
@immutable
class CallRecord {
  const CallRecord({
    required this.cidn,
    required this.username,
    required this.incoming,
    required this.answered,
    required this.at,
    required this.seconds,
  });
  final String cidn;
  final String username;
  final bool incoming;
  final bool answered;
  final DateTime at;
  final int seconds;

  bool get missed => incoming && !answered;

  Map<String, Object> toJson() => {
    'cidn': cidn,
    'username': username,
    'incoming': incoming,
    'answered': answered,
    'at': at.toUtc().millisecondsSinceEpoch,
    'seconds': seconds,
  };

  static CallRecord? fromJson(Object? item) {
    if (item is! Map) return null;
    final cidn = item['cidn'];
    final username = item['username'];
    final incoming = item['incoming'];
    final answered = item['answered'];
    final at = item['at'];
    final seconds = item['seconds'];
    if (cidn is! String ||
        cidnError(cidn) != null ||
        username is! String ||
        username.length > 64 ||
        incoming is! bool ||
        answered is! bool ||
        at is! int ||
        at < 0 ||
        seconds is! int ||
        seconds < 0 ||
        seconds > 7 * 24 * 3600) {
      return null;
    }
    return CallRecord(
      cidn: cidn,
      username: username,
      incoming: incoming,
      answered: answered,
      at: DateTime.fromMillisecondsSinceEpoch(at, isUtc: true).toLocal(),
      seconds: seconds,
    );
  }
}

class RecentsFailure implements Exception {
  const RecentsFailure(this.message);
  final String message;
}

abstract interface class RecentsStore {
  Future<List<CallRecord>> read();
  Future<void> write(List<CallRecord> records);
}

typedef RecentsStoreFactory = RecentsStore Function(
  String origin,
  String accountId,
);

/// Account- and origin-scoped encrypted call history.
class SecureRecentsStore implements RecentsStore {
  SecureRecentsStore(
    String origin,
    String accountId, {
    FlutterSecureStorage? storage,
  }) : _key =
           'connect.recents.v1.${Uri.encodeComponent(origin)}.${Uri.encodeComponent(accountId)}',
       _storage =
           storage ??
           const FlutterSecureStorage(
             aOptions: AndroidOptions(resetOnError: false),
           );
  final String _key;
  final FlutterSecureStorage _storage;

  @override
  Future<List<CallRecord>> read() async {
    final raw = await _storage.read(key: _key);
    if (raw == null) return const [];
    if (raw.length > 128 * 1024) {
      throw const RecentsFailure('Call history could not be read.');
    }
    final Object? data;
    try {
      data = jsonDecode(raw);
    } catch (_) {
      throw const RecentsFailure('Call history could not be read.');
    }
    if (data is! List || data.length > maxRecents) {
      throw const RecentsFailure('Call history could not be read.');
    }
    final records = <CallRecord>[];
    for (final item in data) {
      final record = CallRecord.fromJson(item);
      if (record == null) {
        throw const RecentsFailure('Call history could not be read.');
      }
      records.add(record);
    }
    return records;
  }

  @override
  Future<void> write(List<CallRecord> records) => _storage.write(
    key: _key,
    value: jsonEncode(records.map((r) => r.toJson()).toList()),
  );
}

class MemoryRecentsStore implements RecentsStore {
  MemoryRecentsStore([List<CallRecord> initial = const []])
    : _records = [...initial];
  List<CallRecord> _records;
  @override
  Future<List<CallRecord>> read() async => [..._records];
  @override
  Future<void> write(List<CallRecord> records) async => _records = [...records];
}

class RecentsController extends ChangeNotifier {
  RecentsController(this._store);
  final RecentsStore _store;
  List<CallRecord> _records = const [];

  /// Newest first.
  List<CallRecord> get records => _records;
  bool loading = true;
  String? error;
  bool _disposed = false;
  Future<void> _queue = Future.value();

  List<CallRecord> forCidn(String cidn) =>
      _records.where((r) => r.cidn == cidn).toList();

  String? usernameFor(String cidn) {
    for (final record in _records) {
      if (record.cidn == cidn && record.username.isNotEmpty) {
        return record.username;
      }
    }
    return null;
  }

  Future<void> load() => _queue = _queue.then((_) => _load());

  Future<void> _load() async {
    if (_disposed) return;
    loading = true;
    error = null;
    notifyListeners();
    try {
      final saved = await _store.read();
      if (!_disposed) {
        _records = List.unmodifiable(
          [...saved]..sort((a, b) => b.at.compareTo(a.at)),
        );
      }
    } catch (_) {
      if (!_disposed) error = 'Could not load recent calls.';
    } finally {
      if (!_disposed) {
        loading = false;
        notifyListeners();
      }
    }
  }

  /// Serialized so concurrent call endings cannot drop each other.
  /// Unreadable history is never overwritten.
  Future<void> add(CallRecord record) => _queue = _queue.then((_) async {
    if (_disposed || loading || error != null) return;
    final next = List<CallRecord>.unmodifiable(
      [record, ..._records].take(maxRecents),
    );
    try {
      await _store.write(next);
      if (!_disposed) {
        _records = next;
        notifyListeners();
      }
    } catch (_) {
      // History is a convenience; a failed write never affects calling.
    }
  });

  /// Removes only the selected instances, after the saved history is updated.
  /// Shares the call-ending queue so a new call cannot be lost during deletion.
  Future<void> remove(Iterable<CallRecord> records) {
    final selected = records.toSet();
    final deletion = _queue.then<void>((_) async {
      if (_disposed) return;
      if (loading || error != null) {
        throw const RecentsFailure('Recent calls are unavailable. Try again.');
      }
      final next = List<CallRecord>.unmodifiable(
        _records.where((record) => !selected.contains(record)),
      );
      if (next.length == _records.length) return;
      try {
        await _store.write(next);
      } catch (_) {
        throw const RecentsFailure('Could not delete recent calls. Try again.');
      }
      if (!_disposed) {
        _records = next;
        notifyListeners();
      }
    });
    // Report deletion failures to the caller without blocking later call history.
    _queue = deletion.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return deletion;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
