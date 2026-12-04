import 'package:connect_mobile/models/call_log.dart';
import 'package:connect_mobile/models/connect_store.dart';
import 'package:connect_mobile/models/sample_data.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 12, 3, 10);
  late ConnectStore store;
  setUp(() => store = ConnectStore.demo(now));

  CallLogEntry missedFrom(String cidn, int id) => CallLogEntry(
    id: id,
    cidn: cidn,
    direction: CallDirection.incoming,
    outcome: CallOutcome.missed,
    startedAt: now,
  );

  test('demo store starts with defaults and sorted sample data', () {
    expect(store.demoMode, isTrue);
    expect(store.contacts.map((c) => c.name).first, 'Arjun Shah');
    expect(store.favorites.length, 2);
    expect(store.callLog.length, sampleCallLog(now).length);
    expect(store.unseenMissed, 0);
  });

  test('addContact validates and rejects duplicates', () {
    expect(
      store.addContact(name: ' ', cidn: '1234567890'),
      AddContactResult.invalid,
    );
    expect(
      store.addContact(name: 'Zed', cidn: '123'),
      AddContactResult.invalid,
    );
    expect(
      store.addContact(name: 'x' * 49, cidn: '1234567890'),
      AddContactResult.invalid,
    );
    final maya = store.contacts.firstWhere((c) => c.name == 'Maya Chen');
    expect(
      store.addContact(name: 'Other', cidn: maya.cidn),
      AddContactResult.duplicate,
    );
    expect(
      store.addContact(name: '  Zed Park ', cidn: '1234567890'),
      AddContactResult.added,
    );
    expect(store.contactFor('1234567890')!.name, 'Zed Park');
  });

  test('contacts can be renamed, favorited, blocked and deleted', () {
    final sofia = store.contactFor(sampleContacts()[2].cidn)!;
    var notified = 0;
    store.addListener(() => notified++);
    store.renameContact(sofia, 'Sofia R.');
    store.setFavorite(sofia, true);
    expect(store.favorites, contains(sofia));
    store.setBlocked(sofia, true);
    expect(store.blockedContacts, [sofia]);
    store.deleteContact(sofia);
    expect(store.contactFor(sofia.cidn), isNull);
    expect(notified, 4);
  });

  test('visibleLog hides blocked', () {
    final oliver = store.contactFor(sampleContacts()[1].cidn)!;
    store.setBlocked(oliver, true);
    expect(store.visibleLog.any((e) => e.cidn == oliver.cidn), isFalse);
    expect(store.callLog.any((e) => e.cidn == oliver.cidn), isTrue);
  });

  test('missed calls raise the unseen count until seen', () {
    store.addCallEntry(missedFrom(sampleContacts()[0].cidn, 100));
    store.addCallEntry(missedFrom(sampleContacts()[1].cidn, 101));
    expect(store.unseenMissed, 2);
    expect(store.callLog.first.id, 101);
    store.markMissedSeen();
    expect(store.unseenMissed, 0);
  });

  test('removed entries can be restored in order', () {
    final before = store.callLog.map((e) => e.id).toList();
    final removed = store.removeCallEntries([8, 7]);
    expect(removed.map((e) => e.id), [8, 7]);
    expect(store.callLog.map((e) => e.id), isNot(contains(8)));
    store.restoreCallEntries(removed);
    expect(store.callLog.map((e) => e.id), before);
    store.clearCallLog();
    expect(store.callLog, isEmpty);
  });

  test('search and dialer suggestions', () {
    expect(store.searchContacts('maya').single.name, 'Maya Chen');
    expect(store.searchContacts('619').single.name, 'Sofia Rivera');
    expect(store.searchContacts('').length, store.contacts.length);
    final maya = sampleContacts()[0];
    expect(store.suggestionFor('30'), isNull);
    expect(store.suggestionFor(maya.cidn.substring(0, 4))!.name, 'Maya Chen');
    store.setBlocked(store.contactFor(maya.cidn)!, true);
    expect(store.suggestionFor(maya.cidn.substring(0, 4)), isNull);
  });

  test('reset restores sample data and demo mode', () {
    store.setDemoMode(false);
    store.clearCallLog();
    store.deleteContact(store.contacts.first);
    store.resetDemoData(now);
    expect(store.demoMode, isTrue);
    expect(store.callLog, isNotEmpty);
    expect(store.contacts.length, sampleContacts().length);
  });
}
