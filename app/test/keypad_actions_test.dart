import 'package:connect_mobile/contacts/contacts.dart';
import 'package:connect_mobile/screens/new_call_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'contact_fakes.dart';

void main() {
  testWidgets('paste reads only on demand, validates and never starts a call', (
    tester,
  ) async {
    var reads = 0;
    var fails = false;
    String? clipboard;
    final dialed = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method != 'Clipboard.getData') return null;
        reads++;
        if (fails) throw PlatformException(code: 'unavailable');
        return clipboard == null ? null : {'text': clipboard};
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(home: NewCallScreen(onDial: dialed.add)),
    );
    await tester.pumpAndSettle();
    expect(reads, 0);
    await tester.tap(find.byKey(const ValueKey('dial-1')));
    await tester.pumpAndSettle();
    expect(reads, 0);
    for (final value in [null, 'invalid', '1111111111']) {
      clipboard = value;
      await tester.tap(find.byKey(const ValueKey('paste-cidn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('call-id-error')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('call-id-display')),
          matching: find.text('1'),
        ),
        findsOneWidget,
      );
    }
    fails = true;
    await tester.tap(find.byKey(const ValueKey('paste-cidn')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Unable to paste.'), findsOneWidget);
    fails = false;
    clipboard = ' 987-654-3210 ';
    await tester.tap(find.byKey(const ValueKey('paste-cidn')));
    await tester.pumpAndSettle();
    expect(find.text('987-654-3210'), findsOneWidget);
    expect(find.byKey(const ValueKey('call-id-error')), findsNothing);
    expect(reads, 5);
    expect(dialed, isEmpty);
    await tester.tap(find.byKey(const ValueKey('start-call')));
    await tester.pumpAndSettle();
    expect(dialed, ['9876543210']);
  });

  testWidgets(
    'tapping a grouped CIDN moves the cursor and keypad edits it in place',
    (tester) async {
      final dialed = <String>[];
      await tester.pumpWidget(
        MaterialApp(home: NewCallScreen(onDial: dialed.add)),
      );
      Future<void> tap(String key) async {
        await tester.tap(find.byKey(ValueKey(key)));
        await tester.pump();
      }

      for (final digit in '0123456789'.split('')) {
        await tap('dial-$digit');
      }
      final editable = tester.state<EditableTextState>(
        find.byType(EditableText),
      );
      final render = editable.renderEditable;
      final caret = render.getLocalRectForCaret(const TextPosition(offset: 4));
      await tester.tapAt(render.localToGlobal(caret.center));
      await tester.pump();
      expect(editable.widget.controller.selection.baseOffset, 4);
      await tap('delete-call-id');
      expect(find.text('013-456-789'), findsOneWidget);
      await tap('dial-8');
      expect(find.text('018-345-6789'), findsOneWidget);

      // Replacing a selection works even when the number already has ten digits.
      editable.widget.controller.selection = const TextSelection(
        baseOffset: 4,
        extentOffset: 5,
      );
      await tester.pump();
      await tap('dial-2');
      expect(find.text('018-245-6789'), findsOneWidget);
      await tap('start-call');
      expect(dialed, ['0182456789']);
    },
  );

  testWidgets(
    'contact search fills CIDN and name without calling; cancel preserves input',
    (tester) async {
      final store = MemoryContactsStore()
        ..values = [
          const Contact(cidn: '9876543210', name: 'Work Friend'),
          const Contact(cidn: '2345678901', name: 'Family'),
        ];
      final contacts = ContactsController(store);
      addTearDown(contacts.dispose);
      await contacts.load();
      final dialed = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: NewCallScreen(contacts: contacts, onDial: dialed.add),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('start-call')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('call-id-error')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('choose-contact')));
      await tester.pumpAndSettle();
      final search = find.byKey(const ValueKey('search-picker-contacts'));
      await tester.enterText(search, 'WORK');
      await tester.pumpAndSettle();
      expect(find.text('Work Friend'), findsOneWidget);
      expect(find.text('Family'), findsNothing);
      await tester.enterText(search, 'nobody');
      await tester.pumpAndSettle();
      expect(find.text('No Matching Contacts'), findsOneWidget);
      await tester.enterText(search, '987-654');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('pick-contact-9876543210')));
      await tester.pumpAndSettle();
      expect(find.text('987-654-3210'), findsOneWidget);
      expect(find.byKey(const ValueKey('dialed-contact')), findsOneWidget);
      expect(find.byKey(const ValueKey('call-id-error')), findsNothing);
      expect(dialed, isEmpty);
      await tester.tap(find.byKey(const ValueKey('choose-contact')));
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('987-654-3210'), findsOneWidget);
      expect(dialed, isEmpty);
      await tester.tap(find.byKey(const ValueKey('start-call')));
      await tester.pumpAndSettle();
      expect(dialed, ['9876543210']);
    },
  );

  testWidgets(
    'contact picker handles unreadable storage, retry and an empty list',
    (tester) async {
      final store = MemoryContactsStore()..failRead = true;
      final contacts = ContactsController(store);
      addTearDown(contacts.dispose);
      await contacts.load();
      await tester.pumpWidget(
        MaterialApp(
          home: NewCallScreen(
            contacts: contacts,
            onDial: (_) => fail('Selecting a contact must not call'),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('choose-contact')));
      await tester.pumpAndSettle();
      expect(find.text('Could not load contacts. Try again.'), findsOneWidget);
      store.failRead = false;
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(find.text('No Contacts Yet'), findsOneWidget);
      store.values = [const Contact(cidn: '9876543210', name: 'Work Friend')];
      await contacts.load();
      await tester.pumpAndSettle();
      expect(find.text('Work Friend'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Enter CIDN'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
