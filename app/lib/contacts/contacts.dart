import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../auth/auth_models.dart';

const maxContacts = 1000;

/// A private address-book label, separate from the server's account username.
@immutable
class Contact {
  const Contact({required this.cidn, required this.name});
  final String cidn;
  final String name;

  Map<String, String> toJson() => {'cidn': cidn, 'name': name};
}

String? contactNameError(String value) {
  final name = value.trim();
  if (name.isEmpty) return 'Enter a contact name.';
  if (name.runes.length > 64) return 'Use 64 characters or fewer.';
  if (RegExp(r'[\x00-\x1f\x7f]').hasMatch(name)) {
    return 'Use a name without line breaks or control characters.';
  }
  return null;
}

class ContactsFailure implements Exception {
  const ContactsFailure(this.message);
  final String message;
}

abstract interface class ContactsStore {
  Future<List<Contact>> read();
  Future<void> write(List<Contact> contacts);
}

typedef ContactsStoreFactory = ContactsStore Function(
  String origin,
  String accountId,
);

/// Account- and origin-scoped encrypted storage. No device-contacts permission.
class SecureContactsStore implements ContactsStore {
  SecureContactsStore(
    String origin,
    String accountId, {
    FlutterSecureStorage? storage,
  }) : _key =
           'connect.contacts.v1.${Uri.encodeComponent(origin)}.${Uri.encodeComponent(accountId)}',
       _storage =
           storage ??
           const FlutterSecureStorage(
             aOptions: AndroidOptions(resetOnError: false),
           );
  final String _key;
  final FlutterSecureStorage _storage;

  @override
  Future<List<Contact>> read() async {
    final raw = await _storage.read(key: _key);
    if (raw == null) return const [];
    if (raw.length > 256 * 1024) {
      throw const ContactsFailure('Saved contacts could not be read.');
    }
    final Object? data;
    try {
      data = jsonDecode(raw);
    } catch (_) {
      throw const ContactsFailure('Saved contacts could not be read.');
    }
    if (data is! List || data.length > maxContacts) {
      throw const ContactsFailure('Saved contacts could not be read.');
    }
    final contacts = <Contact>[];
    final cidns = <String>{};
    for (final item in data) {
      if (item is! Map ||
          item['cidn'] is! String ||
          item['name'] is! String ||
          cidnError(item['cidn'] as String) != null ||
          contactNameError(item['name'] as String) != null ||
          !cidns.add(item['cidn'] as String)) {
        throw const ContactsFailure('Saved contacts could not be read.');
      }
      contacts.add(
        Contact(cidn: item['cidn'] as String, name: item['name'] as String),
      );
    }
    return contacts;
  }

  @override
  Future<void> write(List<Contact> contacts) => _storage.write(
    key: _key,
    value: jsonEncode(contacts.map((c) => c.toJson()).toList()),
  );
}

class ContactsController extends ChangeNotifier {
  ContactsController(this._store);
  final ContactsStore _store;
  List<Contact> _contacts = const [];
  List<Contact> get contacts => _contacts;
  bool loading = true;
  bool busy = false;
  String? error;
  bool _disposed = false;

  String? nameFor(String cidn) {
    for (final contact in _contacts) {
      if (contact.cidn == cidn) return contact.name;
    }
    return null;
  }

  Future<void> load() async {
    if (_disposed || busy) return;
    busy = true;
    loading = true;
    error = null;
    notifyListeners();
    try {
      final saved = await _store.read();
      if (!_disposed) _contacts = _sorted(saved);
    } catch (_) {
      if (!_disposed) error = 'Could not load contacts. Try again.';
    } finally {
      if (!_disposed) {
        loading = false;
        busy = false;
        notifyListeners();
      }
    }
  }

  Future<void> save(Contact contact, {String? replacing}) async {
    final validation =
        contactNameError(contact.name) ?? cidnError(contact.cidn);
    if (validation != null) throw ContactsFailure(validation);
    if (replacing != null && !_contacts.any((c) => c.cidn == replacing)) {
      throw const ContactsFailure('This contact no longer exists.');
    }
    if (_contacts.any((c) => c.cidn == contact.cidn && c.cidn != replacing)) {
      throw const ContactsFailure('A contact with this CIDN already exists.');
    }
    if (replacing == null && _contacts.length >= maxContacts) {
      throw const ContactsFailure('You can save up to 1,000 contacts.');
    }
    await _write([
      for (final existing in _contacts)
        if (existing.cidn != replacing) existing,
      Contact(cidn: contact.cidn, name: contact.name.trim()),
    ]);
  }

  Future<void> remove(String cidn) =>
      _write(_contacts.where((c) => c.cidn != cidn).toList());

  Future<void> _write(List<Contact> next) async {
    if (_disposed || loading || busy || error != null) {
      throw const ContactsFailure('Contacts are not ready. Try again.');
    }
    busy = true;
    notifyListeners();
    try {
      final sorted = _sorted(next);
      await _store.write(sorted);
      if (!_disposed) _contacts = sorted;
    } catch (_) {
      throw const ContactsFailure('Could not save contacts. Try again.');
    } finally {
      if (!_disposed) {
        busy = false;
        notifyListeners();
      }
    }
  }

  List<Contact> _sorted(List<Contact> values) => List.unmodifiable(
    [...values]..sort((a, b) {
      final byName = a.name.toLowerCase().compareTo(b.name.toLowerCase());
      return byName == 0 ? a.cidn.compareTo(b.cidn) : byName;
    }),
  );

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
