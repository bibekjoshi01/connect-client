import 'package:connect_mobile/contacts/contacts.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'contact_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test(
    'contacts persist by account and server, with CIDNs preserving zeros',
    () async {
      final store = SecureContactsStore('https://connect.example', 'account-a');
      final contacts = ContactsController(store);
      addTearDown(contacts.dispose);
      await contacts.load();
      await contacts.save(const Contact(cidn: '0123456789', name: ' Alice '));
      expect(contacts.nameFor('0123456789'), 'Alice');
      final restored = ContactsController(
        SecureContactsStore('https://connect.example', 'account-a'),
      );
      addTearDown(restored.dispose);
      await restored.load();
      expect(restored.contacts.single.cidn, '0123456789');
      expect(restored.contacts.single.name, 'Alice');
      expect(
        await SecureContactsStore(
          'https://connect.example',
          'account-b',
        ).read(),
        isEmpty,
      );
      expect(
        await SecureContactsStore('https://other.example', 'account-a').read(),
        isEmpty,
      );
      final records = await const FlutterSecureStorage().readAll();
      expect(records.length, 1);
      expect(records.values.single, isNot(contains('username')));
    },
  );

  test(
    'edit, duplicate prevention and delete preserve other contacts',
    () async {
      final store = MemoryContactsStore();
      final contacts = ContactsController(store);
      addTearDown(contacts.dispose);
      await contacts.load();
      await contacts.save(const Contact(cidn: '0123456789', name: 'Zoe'));
      await contacts.save(const Contact(cidn: '9876543210', name: 'Alice'));
      expect(contacts.contacts.map((c) => c.name), ['Alice', 'Zoe']);
      await expectLater(
        contacts.save(const Contact(cidn: '0123456789', name: 'Other')),
        throwsA(isA<ContactsFailure>()),
      );
      await expectLater(
        contacts.save(
          const Contact(cidn: '9876543210', name: 'Other'),
          replacing: '0123456789',
        ),
        throwsA(isA<ContactsFailure>()),
      );
      await contacts.save(
        const Contact(cidn: '1234567890', name: 'Zoe Updated'),
        replacing: '0123456789',
      );
      expect(contacts.nameFor('0123456789'), isNull);
      expect(contacts.nameFor('1234567890'), 'Zoe Updated');
      await contacts.remove('1234567890');
      expect(contacts.contacts.single.cidn, '9876543210');
      expect((await store.read()).single.name, 'Alice');
    },
  );

  test(
    'failed persistence keeps the last saved list and allows retry',
    () async {
      final store = MemoryContactsStore();
      final contacts = ContactsController(store);
      addTearDown(contacts.dispose);
      await contacts.load();
      await contacts.save(const Contact(cidn: '0123456789', name: 'Alice'));
      store.failWrite = true;
      await expectLater(
        contacts.remove('0123456789'),
        throwsA(isA<ContactsFailure>()),
      );
      expect(contacts.contacts.single.name, 'Alice');
      expect(contacts.busy, isFalse);
      store.failWrite = false;
      await contacts.remove('0123456789');
      expect(contacts.contacts, isEmpty);
    },
  );

  test('unreadable storage is preserved and cannot be overwritten', () async {
    final store = SecureContactsStore('https://connect.example', 'account-a');
    await store.write([const Contact(cidn: '0123456789', name: 'Alice')]);
    const storage = FlutterSecureStorage();
    final key = (await storage.readAll()).keys.single;
    await storage.write(key: key, value: 'malformed synthetic contact record');
    final contacts = ContactsController(store);
    addTearDown(contacts.dispose);
    await contacts.load();
    expect(contacts.error, isNotNull);
    await expectLater(
      contacts.save(const Contact(cidn: '9876543210', name: 'Bob')),
      throwsA(isA<ContactsFailure>()),
    );
    expect(await storage.read(key: key), 'malformed synthetic contact record');
    await storage.write(key: key, value: '[]');
    await contacts.load();
    expect(contacts.error, isNull);
  });

  test('invalid and repeated CIDNs and empty names are rejected', () async {
    final contacts = ContactsController(MemoryContactsStore());
    addTearDown(contacts.dispose);
    await contacts.load();
    for (final cidn in ['123', '1111111111', '0000000000', '012345678a']) {
      await expectLater(
        contacts.save(Contact(cidn: cidn, name: 'Alice')),
        throwsA(isA<ContactsFailure>()),
      );
    }
    for (final name in ['', '   ', 'a' * 65, 'Alice\nBob']) {
      await expectLater(
        contacts.save(Contact(cidn: '0123456789', name: name)),
        throwsA(isA<ContactsFailure>()),
      );
    }
    expect(contacts.contacts, isEmpty);
  });
}
