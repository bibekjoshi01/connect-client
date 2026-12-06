import 'package:connect_mobile/app/connect_app.dart';
import 'package:connect_mobile/auth/auth_controller.dart';
import 'package:connect_mobile/contacts/contacts.dart';
import 'package:connect_mobile/recents/recents.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'app_test.dart' show tapVisible, dial;
import 'auth_fakes.dart';
import 'call_fakes.dart';
import 'contact_fakes.dart';
import 'voice_fakes.dart';

Future<FakeAuthApi> bootContacts(
  WidgetTester tester,
  MemoryContactsStore store,
) async {
  final api = FakeAuthApi();
  final auth = AuthController(
    api: api,
    store: MemorySessionStore()..value = testSession(),
  );
  final calls = responsiveCalls();
  await tester.pumpWidget(
    ConnectApp(
      auth: auth,
      calls: calls,
      voice: fixtureVoice(calls, () => auth.session),
      contactsStore: (_, _) => store,
      recentsStore: (_, _) => MemoryRecentsStore(),
    ),
  );
  await tester.pumpAndSettle();
  addTearDown(() async => tester.pumpWidget(const SizedBox.shrink()));
  return api;
}

void main() {
  testWidgets(
    'save, search, edit and delete a contact while preserving account username',
    (tester) async {
      final store = MemoryContactsStore();
      final api = await bootContacts(tester, store);
      await tapVisible(tester, find.byKey(const ValueKey('contacts-tab')));
      // The account's own card lives on Home, not in the contact list.
      expect(find.textContaining('My card'), findsNothing);
      await tapVisible(tester, find.byKey(const ValueKey('add-contact')));
      await tapVisible(tester, find.byKey(const ValueKey('save-contact')));
      expect(find.text('Enter a contact name.'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('contact-name-field')),
        'Work Friend',
      );
      await tester.enterText(
        find.byKey(const ValueKey('contact-cidn-field')),
        '1111111111',
      );
      await tapVisible(tester, find.byKey(const ValueKey('save-contact')));
      expect(store.values, isEmpty);
      await tester.enterText(
        find.byKey(const ValueKey('contact-cidn-field')),
        peerCidn,
      );
      await tapVisible(tester, find.byKey(const ValueKey('save-contact')));
      expect(store.values.single.name, 'Work Friend');
      expect(find.byKey(ValueKey('contact-$peerCidn')), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('search-contacts')),
        'none',
      );
      await tester.pumpAndSettle();
      expect(find.text('No Matching Contacts'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('search-contacts')),
        'friend',
      );
      await tester.pumpAndSettle();
      expect(find.text('Work Friend'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('search-contacts')),
        peerCidn.substring(0, 5),
      );
      await tester.pumpAndSettle();
      await tapVisible(tester, find.byKey(ValueKey('contact-$peerCidn')));
      await tapVisible(tester, find.byKey(const ValueKey('edit-contact')));
      await tester.enterText(
        find.byKey(const ValueKey('contact-name-field')),
        'Office',
      );
      await tapVisible(tester, find.byKey(const ValueKey('save-contact')));
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('contact-detail-name')))
            .data,
        'Office',
      );
      expect(api.username, 'alice');
      await tapVisible(tester, find.byKey(const ValueKey('delete-contact')));
      await tapVisible(tester, find.text('Cancel'));
      expect(store.values.single.name, 'Office');
      await tapVisible(tester, find.byKey(const ValueKey('delete-contact')));
      await tapVisible(tester, find.byKey(const ValueKey('confirm-action')));
      expect(store.values, isEmpty);
      expect(find.text('No Contacts Yet'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'contact calls use the saved CIDN and show both local name and server username',
    (tester) async {
      final store = MemoryContactsStore()
        ..values = [const Contact(cidn: peerCidn, name: 'Work Friend')];
      await bootContacts(tester, store);
      await tapVisible(tester, find.byKey(const ValueKey('contacts-tab')));
      await tapVisible(tester, find.byKey(ValueKey('contact-$peerCidn')));
      await tapVisible(
        tester,
        find.byKey(const ValueKey('call-contact-detail')),
      );
      expect(find.byKey(const ValueKey('call-peer')), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('call-peer'))).data,
        'Work Friend',
      );
      expect(find.text('@bob · 987-654-3210'), findsOneWidget);
      await tapVisible(tester, find.byKey(const ValueKey('end-call')));
      await tapVisible(tester, find.byKey(const ValueKey('close-call')));
      expect(find.byKey(const ValueKey('contact-detail-name')), findsOneWidget);
    },
  );

  testWidgets(
    'save from Keypad pre-fills CIDN and storage failures keep the form editable',
    (tester) async {
      final store = MemoryContactsStore()..failWrite = true;
      await bootContacts(tester, store);
      await dial(tester, peerCidn);
      await tapVisible(
        tester,
        find.byKey(const ValueKey('save-dialed-contact')),
      );
      expect(
        tester
            .widget<TextFormField>(
              find.byKey(const ValueKey('contact-cidn-field')),
            )
            .controller!
            .text,
        '987-654-3210',
      );
      await tester.enterText(
        find.byKey(const ValueKey('contact-name-field')),
        'Friend',
      );
      await tapVisible(tester, find.byKey(const ValueKey('save-contact')));
      expect(find.text('Could not save contacts. Try again.'), findsOneWidget);
      expect(find.byKey(const ValueKey('contact-name-field')), findsOneWidget);
      store.failWrite = false;
      await tapVisible(tester, find.byKey(const ValueKey('save-contact')));
      expect(find.byKey(const ValueKey('dialer')), findsOneWidget);
      expect(store.values.single.cidn, peerCidn);
      expect(tester.takeException(), isNull);
    },
  );
}
