import 'package:connect_mobile/contacts/contacts.dart';
import 'package:connect_mobile/recents/recents.dart';
import 'package:connect_mobile/screens/recents_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'contact_fakes.dart';

class FailingHistoryStore extends MemoryRecentsStore {
  FailingHistoryStore(super.initial);
  bool fail = false;

  @override
  Future<void> write(List<CallRecord> records) async {
    if (fail) throw StateError('synthetic write failure');
    await super.write(records);
  }
}

CallRecord entry(int minute) => CallRecord(
  cidn: '9876543210',
  username: 'bob',
  incoming: true,
  answered: false,
  at: DateTime(2026, 12, 9, 9, minute),
  seconds: 0,
);

Finder rowFor(CallRecord record) => find.byKey(
  ValueKey('recent-${record.cidn}-${record.at.millisecondsSinceEpoch}'),
);

Future<(RecentsController, List<String>)> mountHistory(
  WidgetTester tester,
  RecentsStore store,
) async {
  final recents = RecentsController(store);
  final contacts = ContactsController(MemoryContactsStore());
  await Future.wait([recents.load(), contacts.load()]);
  final calls = <String>[];
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: RecentsScreen(
          recents: recents,
          contacts: contacts,
          onCall: calls.add,
        ),
      ),
    ),
  );
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    recents.dispose();
    contacts.dispose();
  });
  return (recents, calls);
}

void main() {
  testWidgets(
    'long press selects multiple instances and deletion requires confirmation',
    (tester) async {
      final first = entry(41), second = entry(42), third = entry(43);
      final store = MemoryRecentsStore([third, second, first]);
      final (recents, calls) = await mountHistory(tester, store);
      await tester.longPress(rowFor(first));
      await tester.pumpAndSettle();
      expect(find.text('1 selected'), findsOneWidget);
      await tester.tap(rowFor(third));
      await tester.pumpAndSettle();
      expect(find.text('2 selected'), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      expect(calls, isEmpty);
      await tester.tap(find.byKey(const ValueKey('delete-selected-recents')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(recents.records, [third, second, first]);
      expect(find.text('2 selected'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('delete-selected-recents')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-action')));
      await tester.pumpAndSettle();
      expect(recents.records, [second]);
      expect(await store.read(), [second]);
      expect(find.text('Recents'), findsOneWidget);
      expect(calls, isEmpty);
    },
  );

  testWidgets('selection can be cancelled and failed deletion can be retried', (
    tester,
  ) async {
    final record = entry(41);
    final store = FailingHistoryStore([record])..fail = true;
    final (recents, calls) = await mountHistory(tester, store);
    await tester.longPress(rowFor(record));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('cancel-recent-selection')));
    await tester.pumpAndSettle();
    expect(find.text('Recents'), findsOneWidget);
    expect(recents.records, [record]);
    await tester.longPress(rowFor(record));
    await tester.pumpAndSettle();
    for (final fails in [true, false]) {
      store.fail = fails;
      await tester.tap(find.byKey(const ValueKey('delete-selected-recents')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-action')));
      await tester.pumpAndSettle();
      if (fails) {
        expect(recents.records, [record]);
        expect(
          find.text('Could not delete recent calls. Try again.'),
          findsOneWidget,
        );
        expect(find.text('1 selected'), findsOneWidget);
      }
    }
    expect(recents.records, isEmpty);
    expect(find.text('No Recent Calls'), findsOneWidget);
    expect(calls, isEmpty);
    expect(tester.takeException(), isNull);
  });

  for (final identity in [
    (name: 'Bob', username: 'bob', title: 'Bob'),
    (name: null, username: 'bob', title: '@bob'),
    (name: null, username: '', title: '987-654-3210'),
  ]) {
    testWidgets('recent ${identity.title} calls only after confirmation', (
      tester,
    ) async {
      final record = CallRecord(
        cidn: '9876543210',
        username: identity.username,
        incoming: true,
        answered: false,
        at: DateTime(2026, 12, 9, 9, 41),
        seconds: 0,
      );
      final recents = RecentsController(MemoryRecentsStore([record]));
      final contacts = ContactsController(
        MemoryContactsStore()
          ..values = [
            if (identity.name != null)
              Contact(cidn: record.cidn, name: identity.name!),
          ],
      );
      await Future.wait([recents.load(), contacts.load()]);
      final calls = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RecentsScreen(
              recents: recents,
              contacts: contacts,
              onCall: calls.add,
            ),
          ),
        ),
      );
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        recents.dispose();
        contacts.dispose();
      });
      final row = find.byKey(
        ValueKey('recent-${record.cidn}-${record.at.millisecondsSinceEpoch}'),
      );
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(find.text('Call ${identity.title}?'), findsOneWidget);
      expect(calls, isEmpty);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(calls, isEmpty);

      await tester.tap(row);
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(calls, isEmpty);

      await tester.tap(row);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-recent-call')));
      await tester.pumpAndSettle();
      expect(calls, [record.cidn]);
      expect(find.byType(AlertDialog), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
}
