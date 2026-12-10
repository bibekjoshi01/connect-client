import 'dart:async';
import 'dart:convert';

import 'package:connect_mobile/recents/recents.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

CallRecord record(String cidn, {bool incoming = false, bool answered = true}) =>
    CallRecord(
      cidn: cidn,
      username: 'bob',
      incoming: incoming,
      answered: answered,
      at: DateTime(2026, 12, 6, 9, 41),
      seconds: answered ? 125 : 0,
    );

class DelayedRecentsStore extends MemoryRecentsStore {
  DelayedRecentsStore(super.initial);
  Completer<void>? gate;
  final writing = Completer<void>();
  bool fail = false;

  @override
  Future<void> write(List<CallRecord> records) async {
    if (fail) throw StateError('synthetic write failure');
    if (gate != null) {
      if (!writing.isCompleted) writing.complete();
      await gate!.future;
      gate = null;
    }
    await super.write(records);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'history is newest first, bounded and marks unanswered incoming as missed',
    () async {
      final store = MemoryRecentsStore();
      final recents = RecentsController(store);
      await recents.load();
      for (var i = 0; i < maxRecents + 5; i++) {
        await recents.add(
          record('9876543210', incoming: i.isEven, answered: i % 3 == 0),
        );
      }
      expect(recents.records, hasLength(maxRecents));
      expect((await store.read()), hasLength(maxRecents));
      expect(
        record('9876543210', incoming: true, answered: false).missed,
        isTrue,
      );
      expect(record('9876543210', answered: false).missed, isFalse);
      recents.dispose();
    },
  );

  test('unreadable history is reported and never overwritten', () async {
    FlutterSecureStorage.setMockInitialValues({});
    const storage = FlutterSecureStorage();
    final store = SecureRecentsStore(
      'https://example.test',
      'acct',
      storage: storage,
    );
    const key = 'connect.recents.v1.https%3A%2F%2Fexample.test.acct';
    final corrupt = jsonEncode([
      {
        'cidn': '1111111111',
        'username': 'x',
        'incoming': true,
        'answered': false,
        'at': 1,
        'seconds': 0,
      },
    ]);
    await storage.write(key: key, value: corrupt);
    final recents = RecentsController(store);
    await recents.load();
    expect(recents.error, isNotNull);
    await recents.add(record('9876543210'));
    expect(await storage.read(key: key), corrupt);
    await expectLater(
      recents.remove([record('9876543210')]),
      throwsA(isA<RecentsFailure>()),
    );
    expect(await storage.read(key: key), corrupt);
    recents.dispose();
  });

  test('valid history round-trips through secure storage', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final store = SecureRecentsStore('https://example.test', 'acct');
    await store.write([record('9876543210', incoming: true, answered: false)]);
    final read = await store.read();
    expect(read.single.cidn, '9876543210');
    expect(read.single.missed, isTrue);
  });

  test(
    'legacy quality fields are dropped when call history is saved',
    () async {
      const key = 'connect.recents.v1.https%3A%2F%2Fexample.test.acct';
      final old = record('9876543210', incoming: true).toJson();
      FlutterSecureStorage.setMockInitialValues({
        key: jsonEncode([
          {
            ...old,
            'quality': {'rtt_ms': 45, 'jitter_ms': 12},
          },
        ]),
      });
      const storage = FlutterSecureStorage();
      final recents = RecentsController(
        SecureRecentsStore('https://example.test', 'acct', storage: storage),
      );
      addTearDown(recents.dispose);
      await recents.load();
      expect(recents.records.single.toJson(), old);

      final latest = record('1234567890');
      await recents.add(latest);
      expect(jsonDecode((await storage.read(key: key))!), [
        latest.toJson(),
        old,
      ]);
    },
  );

  test(
    'deletion persists selected instances and preserves concurrent new calls',
    () async {
      final first = record('9876543210');
      final second = record('9876543210', incoming: true);
      final latest = record('1234567890');
      final store = DelayedRecentsStore([first, second])
        ..gate = Completer<void>();
      final recents = RecentsController(store);
      await recents.load();
      final deletion = recents.remove([first]);
      await store.writing.future;
      final addition = recents.add(latest);
      expect(recents.records, [first, second]);
      store.gate!.complete();
      await deletion;
      await addition;
      expect(recents.records, [latest, second]);
      expect(await store.read(), [latest, second]);
      recents.dispose();
    },
  );

  test(
    'failed deletion retains history and does not block later writes',
    () async {
      final first = record('9876543210');
      final latest = record('1234567890');
      final store = DelayedRecentsStore([first])..fail = true;
      final recents = RecentsController(store);
      await recents.load();
      await expectLater(
        recents.remove([first]),
        throwsA(isA<RecentsFailure>()),
      );
      expect(recents.records, [first]);
      expect(await store.read(), [first]);
      store.fail = false;
      await recents.add(latest);
      expect(recents.records, [latest, first]);
      recents.dispose();
    },
  );
}
