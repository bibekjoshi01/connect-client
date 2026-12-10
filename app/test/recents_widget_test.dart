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
  bool incoming = true,
  bool answered = false,
}) => CallRecord(
  cidn: cidn,
  username: username,
  incoming: incoming,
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
  testWidgets('unnamed calls use a username already known in history', (
    tester,
  ) async {
    final unnamed = entry(2, username: '', incoming: false);
    final known = entry(1);
    await mountHistory(tester, MemoryRecentsStore([unnamed, known]));
    expect(
      find.descendant(of: rowFor(unnamed), matching: find.text('@bob')),
      findsOneWidget,
    );
  });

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
    'a row with 14 calls counts as one selection and keeps other runs',
    (tester) async {
      final run = [for (var minute = 45; minute >= 32; minute--) entry(minute)];
      final latest = run.first, previous = run[1], older = entry(30);
      final other = entry(31, cidn: '1234567890', username: 'alice');
      final store = MemoryRecentsStore([...run, other, older]);
      final (recents, calls) = await mountHistory(tester, store);
      expect(rowFor(latest), findsOneWidget);
      expect(rowFor(previous), findsNothing);
      expect(rowFor(other), findsOneWidget);
      expect(rowFor(older), findsOneWidget);
      expect(find.text(' (14)'), findsOneWidget);
      expect(recents.records, hasLength(16));
      await tester.tap(rowFor(latest));
      await tester.pumpAndSettle();
      expect(find.text('Call @bob?'), findsOneWidget);
      expect(calls, isEmpty);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      await tester.longPress(rowFor(latest));
      await tester.pumpAndSettle();
      expect(find.text('1 selected'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('delete-selected-recents')));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('This will remove 14 call entries.'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('confirm-action')));
      await tester.pumpAndSettle();
      expect(recents.records, [other, older]);
      expect(await store.read(), [other, older]);
      expect(calls, isEmpty);
    },
  );

  testWidgets('the same contact has a separate row for each call outcome', (
    tester,
  ) async {
    final missed = entry(45), previousMissed = entry(44);
    final incoming = entry(43, answered: true);
    final outgoing = entry(42, incoming: false, answered: true);
    final unanswered = entry(41, incoming: false);
    final store = MemoryRecentsStore([
      missed,
      previousMissed,
      incoming,
      outgoing,
      unanswered,
    ]);
    await mountHistory(tester, store);

    expect(rowFor(previousMissed), findsNothing);
    expect(
      find.descendant(of: rowFor(missed), matching: find.text(' (2)')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: rowFor(missed), matching: find.text('Missed')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: rowFor(incoming),
        matching: find.byIcon(Icons.south_west_rounded),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: rowFor(outgoing),
        matching: find.byIcon(Icons.north_east_rounded),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: rowFor(unanswered),
        matching: find.text('Not answered'),
      ),
      findsOneWidget,
    );

    await tester.longPress(rowFor(missed));
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsOneWidget);
    await tester.tap(rowFor(outgoing));
    await tester.pumpAndSettle();
    expect(find.text('2 selected'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('delete-selected-recents')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-action')));
    await tester.pumpAndSettle();
    expect(await store.read(), [incoming, unanswered]);
  });

  testWidgets(
    'search and missed filters cannot merge runs across a hidden caller',
    (tester) async {
      final answered = entry(46, answered: true);
      final latest = entry(45), previous = entry(44), older = entry(42);
      final other = entry(
        43,
        cidn: '1234567890',
        username: 'alice',
        answered: true,
      );
      await mountHistory(
        tester,
        MemoryRecentsStore([answered, latest, previous, other, older]),
      );
      await tester.enterText(
        find.byKey(const ValueKey('search-recents')),
        'bob',
      );
      await tester.pumpAndSettle();
      expect(rowFor(answered), findsOneWidget);
      expect(rowFor(latest), findsOneWidget);
      expect(rowFor(older), findsOneWidget);
      expect(rowFor(other), findsNothing);
      expect(find.text(' (2)'), findsOneWidget);
      expect(find.text(' (3)'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('filter-missed')));
      await tester.pumpAndSettle();
      expect(rowFor(answered), findsNothing);
      expect(rowFor(latest), findsOneWidget);
      expect(rowFor(previous), findsNothing);
      expect(rowFor(older), findsOneWidget);
      expect(find.text(' (2)'), findsOneWidget);
      expect(find.text(' (3)'), findsNothing);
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
      expect(find.text('1 selected'), findsOneWidget);
      await recents.add(newCall);
      await tester.pumpAndSettle();
      expect(find.text(' (3)'), findsOneWidget);
      expect(find.text('1 selected'), findsOneWidget);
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
      expect(find.text('Recents'), findsNothing);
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
    expect(find.text('Recents'), findsNothing);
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
