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

CallRecord entry(
  int minute, {
  String cidn = '9876543210',
  String username = 'bob',
  bool answered = false,
}) => CallRecord(
  cidn: cidn,
  username: username,
  incoming: true,
  answered: answered,
  at: DateTime(2026, 12, 9, 9, minute),
  seconds: answered ? 60 : 0,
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
  testWidgets('consecutive calls across midnight remain one group', (
    tester,
  ) async {
    final latest = entry(1);
    final older = CallRecord(
      cidn: latest.cidn,
      username: latest.username,
      incoming: true,
      answered: false,
      at: DateTime(2026, 12, 8, 23, 59),
      seconds: 0,
    );
    await mountHistory(tester, MemoryRecentsStore([latest, older]));
    expect(rowFor(latest), findsOneWidget);
    expect(rowFor(older), findsNothing);
    expect(find.text(' (2)'), findsOneWidget);
  });

  testWidgets('a full history group remains readable at large text size', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await mountHistory(
      tester,
      MemoryRecentsStore([
        for (var minute = 1; minute <= maxRecents; minute++) entry(minute),
      ]),
    );
    await tester.pumpAndSettle();
    expect(find.text(' ($maxRecents)'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'consecutive calls share a counted row and group deletion keeps other runs',
    (tester) async {
      final latest = entry(45), previous = entry(44), older = entry(42);
      final other = entry(43, cidn: '1234567890', username: 'alice');
      final store = MemoryRecentsStore([latest, previous, other, older]);
      final (recents, calls) = await mountHistory(tester, store);
      expect(rowFor(latest), findsOneWidget);
      expect(rowFor(previous), findsNothing);
      expect(rowFor(other), findsOneWidget);
      expect(rowFor(older), findsOneWidget);
      expect(find.text(' (2)'), findsOneWidget);
      expect(recents.records, hasLength(4));
      await tester.tap(rowFor(latest));
      await tester.pumpAndSettle();
      expect(find.text('Call @bob?'), findsOneWidget);
      expect(calls, isEmpty);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      await tester.longPress(rowFor(latest));
      await tester.pumpAndSettle();
      expect(find.text('2 selected'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('delete-selected-recents')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-action')));
      await tester.pumpAndSettle();
      expect(recents.records, [other, older]);
      expect(await store.read(), [other, older]);
      expect(calls, isEmpty);
    },
  );

  testWidgets(
    'search and missed filters cannot merge runs across a hidden caller',
    (tester) async {
      final latest = entry(45, answered: true),
          previous = entry(44),
          older = entry(42);
      final other = entry(
        43,
        cidn: '1234567890',
        username: 'alice',
        answered: true,
      );
      await mountHistory(
        tester,
        MemoryRecentsStore([latest, previous, other, older]),
      );
      await tester.enterText(
        find.byKey(const ValueKey('search-recents')),
        'bob',
      );
      await tester.pumpAndSettle();
      expect(rowFor(latest), findsOneWidget);
      expect(rowFor(older), findsOneWidget);
      expect(rowFor(other), findsNothing);
      expect(find.text(' (2)'), findsOneWidget);
      expect(find.text(' (3)'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('filter-missed')));
      await tester.pumpAndSettle();
      expect(rowFor(previous), findsOneWidget);
      expect(rowFor(older), findsOneWidget);
      expect(rowFor(latest), findsNothing);
      expect(find.text(' (2)'), findsNothing);
    },
  );

  testWidgets(
    'a new call joining a selected group is not silently selected for deletion',
    (tester) async {
      final latest = entry(44), previous = entry(43), newCall = entry(45);
      final store = MemoryRecentsStore([latest, previous]);
      final (recents, calls) = await mountHistory(tester, store);
      await tester.longPress(rowFor(latest));
      await tester.pumpAndSettle();
      expect(find.text('2 selected'), findsOneWidget);
      await recents.add(newCall);
      await tester.pumpAndSettle();
      expect(find.text(' (3)'), findsOneWidget);
      expect(find.text('2 selected'), findsOneWidget);
      expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isNull);
      await tester.tap(find.byKey(const ValueKey('delete-selected-recents')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-action')));
      await tester.pumpAndSettle();
      expect(recents.records, [newCall]);
      expect(await store.read(), [newCall]);
      expect(calls, isEmpty);
    },
  );

  testWidgets(
    'long press selects multiple instances and deletion requires confirmation',
    (tester) async {
      final first = entry(41),
          second = entry(42, cidn: '1234567890'),
          third = entry(43);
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
