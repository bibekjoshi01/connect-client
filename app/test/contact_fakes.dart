import 'package:connect_mobile/contacts/contacts.dart';

class MemoryContactsStore implements ContactsStore {
  List<Contact> values = [];
  bool failRead = false, failWrite = false;

  @override
  Future<List<Contact>> read() async {
    if (failRead) throw StateError('synthetic read failure');
    return List.of(values);
  }

  @override
  Future<void> write(List<Contact> contacts) async {
    if (failWrite) throw StateError('synthetic write failure');
    values = List.of(contacts);
  }
}
