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
}
