import 'package:flutter/foundation.dart';

import 'call_log.dart';
import 'cidn.dart';
import 'contact.dart';
import 'sample_data.dart';

enum AddContactResult { added, duplicate, invalid }

const _maxNameLength = 48;
final _nonDigits = RegExp(r'[^0-9]');

/// Everything the app shows that is not the live call. In memory only:
/// persistence needs a separate storage and security design.
class ConnectStore extends ChangeNotifier {
  ConnectStore({
    List<Contact> contacts = const [],
    List<CallLogEntry> callLog = const [],
  }) : _contacts = [...contacts],
       _callLog = [...callLog] {
    _sortLog();
  }

  factory ConnectStore.demo(DateTime now) =>
      ConnectStore(contacts: sampleContacts(), callLog: sampleCallLog(now));

  final List<Contact> _contacts;
  final List<CallLogEntry> _callLog;

  bool _demoMode = true;
  int _unseenMissed = 0;

  bool get demoMode => _demoMode;
  int get unseenMissed => _unseenMissed;

  List<Contact> get contacts => List.unmodifiable(
    [..._contacts]
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase())),
  );
  List<Contact> get favorites =>
      contacts.where((c) => c.favorite && !c.blocked).toList();
  List<Contact> get blockedContacts =>
      contacts.where((c) => c.blocked).toList();
  List<CallLogEntry> get callLog => List.unmodifiable(_callLog);
  List<CallLogEntry> get visibleLog {
    final blocked = {
      for (final c in _contacts)
        if (c.blocked) c.cidn,
    };
    return _callLog.where((e) => !blocked.contains(e.cidn)).toList();
  }

  void setDemoMode(bool value) => _update(() => _demoMode = value);

  Contact? contactFor(String cidn) {
    for (final c in _contacts) {
      if (c.cidn == cidn) return c;
    }
    return null;
  }

  AddContactResult addContact({required String name, required String cidn}) {
    final trimmed = name.trim();
    if (trimmed.isEmpty ||
        trimmed.length > _maxNameLength ||
        !isValidCidn(cidn)) {
      return AddContactResult.invalid;
    }
    if (contactFor(cidn) != null) return AddContactResult.duplicate;
    _update(() => _contacts.add(Contact(cidn: cidn, name: trimmed)));
    return AddContactResult.added;
  }

  void renameContact(Contact contact, String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty || trimmed.length > _maxNameLength) return;
    _update(() => contact.name = trimmed);
  }

  void setFavorite(Contact contact, bool value) =>
      _update(() => contact.favorite = value);
  void setBlocked(Contact contact, bool value) =>
      _update(() => contact.blocked = value);
  void deleteContact(Contact contact) =>
      _update(() => _contacts.remove(contact));

  /// Matches names case-insensitively, or CIDNs containing the query digits.
  List<Contact> searchContacts(String query) {
    final text = query.trim().toLowerCase();
    if (text.isEmpty) return contacts;
    final digits = text.replaceAll(_nonDigits, '');
    return contacts
        .where(
          (c) =>
              c.name.toLowerCase().contains(text) ||
              (digits.isNotEmpty && c.cidn.contains(digits)),
        )
        .toList();
  }

  /// First unblocked contact whose CIDN starts with [digits] (3+ digits).
  Contact? suggestionFor(String digits) {
    if (digits.length < 3) return null;
    for (final c in contacts) {
      if (!c.blocked && c.cidn.startsWith(digits)) return c;
    }
    return null;
  }

  void addCallEntry(CallLogEntry entry) => _update(() {
    _callLog.add(entry);
    _sortLog();
    if (entry.isMissed) _unseenMissed++;
  });

  List<CallLogEntry> removeCallEntries(Iterable<int> ids) {
    final remove = ids.toSet();
    final removed = _callLog.where((e) => remove.contains(e.id)).toList();
    _update(() => _callLog.removeWhere((e) => remove.contains(e.id)));
    return removed;
  }

  void restoreCallEntries(List<CallLogEntry> entries) => _update(() {
    _callLog.addAll(entries);
    _sortLog();
  });

  void clearCallLog() => _update(_callLog.clear);

  void markMissedSeen() {
    if (_unseenMissed == 0) return;
    _update(() => _unseenMissed = 0);
  }

  void resetDemoData(DateTime now) => _update(() {
    _contacts
      ..clear()
      ..addAll(sampleContacts());
    _callLog
      ..clear()
      ..addAll(sampleCallLog(now));
    _sortLog();
    _demoMode = true;
    _unseenMissed = 0;
  });

  void _sortLog() => _callLog.sort((a, b) {
    final byTime = b.startedAt.compareTo(a.startedAt);
    return byTime != 0 ? byTime : b.id.compareTo(a.id);
  });

  void _update(void Function() change) {
    change();
    notifyListeners();
  }
}
