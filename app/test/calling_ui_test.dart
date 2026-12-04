import 'package:connect_mobile/models/sample_data.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'auth_fakes.dart' show testPassword;
import 'app_test.dart' show dial, enterPreview, tapVisible, testApp;

final maya = sampleContacts()[0];
final oliver = sampleContacts()[1];

Future<void> signedIn(WidgetTester tester) async {
  await tester.pumpWidget(testApp(tester));
  await tester.pumpAndSettle();
  await enterPreview(tester);
}

Future<void> tab(WidgetTester tester, String name) =>
    tapVisible(tester, find.byKey(ValueKey('$name-tab')));

Future<void> addContact(WidgetTester tester, String name, String cidn) async {
  await tab(tester, 'contacts');
  await tapVisible(tester, find.byKey(const ValueKey('add-contact')));
  await tester.enterText(
    find.byKey(const ValueKey('contact-name-field')),
    name,
  );
  await tester.enterText(
    find.byKey(const ValueKey('contact-cidn-field')),
    cidn,
  );
  await tapVisible(tester, find.byKey(const ValueKey('save-contact')));
}

void main() {
  testWidgets('keypad suggests contacts and saves unknown CIDNs', (
    tester,
  ) async {
    await signedIn(tester);
    await dial(tester, maya.cidn.substring(0, 4));
    expect(find.text('${maya.name} · ${maya.cidn}'), findsOneWidget);
    await tapVisible(tester, find.byKey(const ValueKey('dial-suggestion')));
    expect(find.text('10/10'), findsOneWidget);
    expect(find.text(maya.name), findsOneWidget);
    await tester.longPress(find.byKey(const ValueKey('delete-call-id')));
    await tester.pumpAndSettle();
    await dial(tester, '5550101234');
    await tapVisible(tester, find.byKey(const ValueKey('add-dialed-contact')));
    expect(
      tester
          .widget<EditableText>(
            find.descendant(
              of: find.byKey(const ValueKey('contact-cidn-field')),
              matching: find.byType(EditableText),
            ),
          )
          .controller
          .text,
      '5550101234',
    );
    await tester.enterText(
      find.byKey(const ValueKey('contact-name-field')),
      'Priya Nair',
    );
    await tapVisible(tester, find.byKey(const ValueKey('save-contact')));
    expect(find.text('Priya Nair'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a call from the keypad is logged in Recents', (tester) async {
    await signedIn(tester);
    await dial(tester, oliver.cidn);
    await tapVisible(tester, find.byKey(const ValueKey('preview-call')));
    expect(find.text('Calling…'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(seconds: 5));
    await tapVisible(tester, find.byKey(const ValueKey('end-call')));
    await tapVisible(tester, find.byKey(const ValueKey('close-call-preview')));
    expect(find.text('0/10'), findsOneWidget);
    await tab(tester, 'recents');
    expect(find.byKey(const ValueKey('recent-1000')), findsOneWidget);
  });

  testWidgets('a hidden call keeps a banner that returns to it', (
    tester,
  ) async {
    await signedIn(tester);
    await tab(tester, 'home');
    await tapVisible(tester, find.text(maya.name));
    expect(find.text('Calling…'), findsOneWidget);
    await tapVisible(tester, find.byKey(const ValueKey('close-call-preview')));
    expect(find.byKey(const ValueKey('ongoing-call')), findsOneWidget);
    await tapVisible(tester, find.byKey(const ValueKey('ongoing-call')));
    await tapVisible(tester, find.byKey(const ValueKey('end-call')));
    await tapVisible(tester, find.byKey(const ValueKey('close-call-preview')));
    expect(find.byKey(const ValueKey('ongoing-call')), findsNothing);
  });

  testWidgets('recents filter missed calls, delete with undo and clear', (
    tester,
  ) async {
    await signedIn(tester);
    await tab(tester, 'recents');
    final rows = find.byWidgetPredicate(
      (w) => w is Dismissible && '${w.key}'.contains('recent-'),
    );
    final all = rows.evaluate().length;
    expect(all, greaterThan(3));
    await tapVisible(tester, find.byKey(const ValueKey('filter-missed')));
    final missed = rows.evaluate().length;
    expect(missed, inInclusiveRange(1, all - 1));
    await tapVisible(tester, find.byKey(const ValueKey('filter-all')));
    await tester.drag(rows.first, const Offset(-600, 0));
    await tester.pumpAndSettle();
    expect(rows.evaluate().length, all - 1);
    await tapVisible(tester, find.text('Undo'));
    expect(rows.evaluate().length, all);
    await tapVisible(tester, find.byKey(const ValueKey('clear-history')));
    await tapVisible(tester, find.byKey(const ValueKey('confirm-action')));
    expect(find.text('No calls yet'), findsOneWidget);
  });

  testWidgets('contacts search, validate, favorite, block and delete', (
    tester,
  ) async {
    await signedIn(tester);
    await tab(tester, 'contacts');
    await tester.enterText(
      find.byKey(const ValueKey('contacts-search')),
      'sof',
    );
    await tester.pumpAndSettle();
    expect(find.text('Sofia Rivera'), findsOneWidget);
    expect(find.text(maya.name), findsNothing);
    await tester.enterText(find.byKey(const ValueKey('contacts-search')), '');
    await tapVisible(tester, find.byKey(const ValueKey('add-contact')));
    await tapVisible(tester, find.byKey(const ValueKey('save-contact')));
    expect(find.text('Enter a name.'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('contact-name-field')),
      'Copy',
    );
    await tester.enterText(
      find.byKey(const ValueKey('contact-cidn-field')),
      '1111111111',
    );
    await tapVisible(tester, find.byKey(const ValueKey('save-contact')));
    expect(find.textContaining('Repeated-digit'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('contact-cidn-field')),
      maya.cidn,
    );
    await tapVisible(tester, find.byKey(const ValueKey('save-contact')));
    expect(find.text('This CIDN is already in your contacts.'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tapVisible(tester, find.text('Sofia Rivera'));
    await tapVisible(tester, find.byKey(const ValueKey('favorite-contact')));
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tab(tester, 'home');
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('favorites')),
        matching: find.text('Sofia Rivera'),
      ),
      findsOneWidget,
    );

    await tab(tester, 'contacts');
    await tapVisible(tester, find.text(maya.name));
    await tapVisible(tester, find.byKey(const ValueKey('block-contact')));
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tab(tester, 'recents');
    expect(find.textContaining(maya.name), findsNothing);

    await tab(tester, 'contacts');
    await tapVisible(tester, find.text('Arjun Shah'));
    await tapVisible(tester, find.byKey(const ValueKey('delete-contact')));
    await tapVisible(tester, find.byKey(const ValueKey('confirm-action')));
    expect(find.text('Arjun Shah'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('calling settings simulate incoming calls and turn demo off', (
    tester,
  ) async {
    await signedIn(tester);
    await tapVisible(tester, find.byKey(const ValueKey('open-settings')));
    await tapVisible(tester, find.byKey(const ValueKey('calling-settings')));
    await tapVisible(tester, find.byKey(const ValueKey('simulate-incoming')));
    expect(find.text('Incoming voice call'), findsOneWidget);
    await tapVisible(tester, find.byKey(const ValueKey('accept-call')));
    await tapVisible(tester, find.byKey(const ValueKey('end-call')));
    await tapVisible(tester, find.byKey(const ValueKey('close-call-preview')));
    await tapVisible(tester, find.byKey(const ValueKey('demo-mode')));
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Off'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await dial(tester, oliver.cidn);
    await tapVisible(tester, find.byKey(const ValueKey('preview-call')));
    expect(find.text('Not connected to Connect'), findsOneWidget);
  });

  testWidgets('logging out clears contacts added on this device', (
    tester,
  ) async {
    await signedIn(tester);
    await addContact(tester, 'Priya Nair', '5550101234');
    expect(find.text('Priya Nair'), findsOneWidget);
    await tapVisible(tester, find.byKey(const ValueKey('open-settings')));
    await tapVisible(tester, find.byKey(const ValueKey('logout')));
    await tapVisible(tester, find.byKey(const ValueKey('confirm-action')));
    await tapVisible(tester, find.text('Create an account'));
    await enterPreviewFromSignup(tester);
    await tab(tester, 'contacts');
    expect(find.text('Priya Nair'), findsNothing);
    expect(find.text(maya.name), findsOneWidget);
  });
}

Future<void> enterPreviewFromSignup(WidgetTester tester) async {
  await tester.enterText(find.byKey(const ValueKey('username-field')), 'alice');
  for (final key in ['new-password-field', 'confirm-password-field']) {
    await tester.enterText(find.byKey(ValueKey(key)), testPassword);
  }
  await tapVisible(tester, find.byKey(const ValueKey('submit-account')));
  await tapVisible(tester, find.byKey(const ValueKey('saved-codes')));
  await tapVisible(tester, find.byKey(const ValueKey('continue-after-codes')));
}
