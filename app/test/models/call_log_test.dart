import 'package:connect_mobile/models/call_log.dart';
import 'package:connect_mobile/models/cidn.dart';
import 'package:connect_mobile/models/contact.dart';
import 'package:connect_mobile/models/sample_data.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 12, 3, 10, 0);

  test('sectionLabel uses calendar days', () {
    expect(sectionLabel(DateTime(2026, 12, 3, 0, 1), now), 'Today');
    expect(sectionLabel(DateTime(2026, 12, 2, 23, 59), now), 'Yesterday');
    expect(sectionLabel(DateTime(2026, 11, 30, 9), now), 'Monday');
    expect(sectionLabel(DateTime(2026, 11, 26, 9), now), '26 Nov');
    expect(sectionLabel(DateTime(2025, 11, 26, 9), now), '26 Nov 2025');
  });

  test('groupCallLog merges only consecutive identical calls on one day', () {
    CallLogEntry entry(int id, String cidn, CallOutcome outcome, DateTime at) =>
        CallLogEntry(
          id: id,
          cidn: cidn,
          direction: CallDirection.incoming,
          outcome: outcome,
          startedAt: at,
        );
    const a = '1112223334';
    const b = '5556667778';
    final groups = groupCallLog([
      entry(5, a, CallOutcome.answered, DateTime(2026, 12, 3, 9, 50)),
      entry(4, a, CallOutcome.answered, DateTime(2026, 12, 3, 9, 40)),
      entry(3, b, CallOutcome.missed, DateTime(2026, 12, 3, 9, 30)),
      entry(2, a, CallOutcome.answered, DateTime(2026, 12, 3, 9, 20)),
      entry(1, a, CallOutcome.answered, DateTime(2026, 12, 2, 9, 20)),
    ]);
    expect(groups.map((g) => g.count), [2, 1, 1, 1]);
    expect(groups.first.latest.id, 5);
  });

  test('timers', () {
    expect(formatCallTimer(const Duration(seconds: 65)), '01:05');
    expect(formatCallTimer(const Duration(hours: 1, seconds: 5)), '1:00:05');
    expect(
      formatLogDuration(const Duration(minutes: 4, seconds: 32)),
      '4 min 32 sec',
    );
    expect(formatLogDuration(const Duration(seconds: 45)), '45 sec');
    expect(
      formatLogDuration(const Duration(hours: 1, minutes: 2)),
      '1 h 02 min',
    );
  });

  test('missed entries report isMissed', () {
    final missed = CallLogEntry(
      id: 1,
      cidn: '1112223334',
      direction: CallDirection.incoming,
      outcome: CallOutcome.missed,
      startedAt: now,
    );
    expect(missed.isMissed, isTrue);
  });

  test('sample data is valid', () {
    final contacts = sampleContacts();
    expect(contacts, isA<List<Contact>>());
    expect(contacts.every((c) => isValidCidn(c.cidn)), isTrue);
    expect(contacts.map((c) => c.cidn).toSet().length, contacts.length);
    expect(contacts.where((c) => c.favorite).length, 2);
    final log = sampleCallLog(now);
    expect(log.map((e) => e.id).toSet().length, log.length);
    expect(log.first.startedAt.isAfter(log.last.startedAt), isTrue);
    expect(log.any((e) => e.isMissed), isTrue);
  });
}
