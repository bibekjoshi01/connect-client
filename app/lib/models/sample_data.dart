import 'call_log.dart';
import 'contact.dart';

/// Fictional demo data. These CIDNs are not real Connect accounts.
List<Contact> sampleContacts() => [
  Contact(cidn: '3017724416', name: 'Maya Chen', favorite: true),
  Contact(cidn: '3024419908', name: 'Oliver James', favorite: true),
  Contact(cidn: '6195530271', name: 'Sofia Rivera'),
  Contact(cidn: '7181190634', name: 'Arjun Shah'),
  Contact(cidn: '5034462817', name: 'Lena Novak'),
];

/// Newest-first demo history placed relative to [now].
List<CallLogEntry> sampleCallLog(DateTime now) {
  final contacts = sampleContacts();
  final maya = contacts[0].cidn;
  final oliver = contacts[1].cidn;
  final sofia = contacts[2].cidn;
  final arjun = contacts[3].cidn;
  final lena = contacts[4].cidn;
  DateTime daysAgo(int days, int hour, int minute) =>
      DateTime(now.year, now.month, now.day - days, hour, minute);
  CallLogEntry entry(
    int id,
    String cidn,
    CallDirection direction,
    CallOutcome outcome,
    DateTime at, [
    Duration duration = Duration.zero,
  ]) => CallLogEntry(
    id: id,
    cidn: cidn,
    direction: direction,
    outcome: outcome,
    startedAt: at,
    duration: duration,
  );
  const incoming = CallDirection.incoming;
  const outgoing = CallDirection.outgoing;
  return [
    entry(
      8,
      maya,
      incoming,
      CallOutcome.answered,
      now.subtract(const Duration(minutes: 18)),
      const Duration(minutes: 12, seconds: 8),
    ),
    entry(
      7,
      maya,
      incoming,
      CallOutcome.answered,
      now.subtract(const Duration(minutes: 40)),
      const Duration(minutes: 3, seconds: 15),
    ),
    entry(
      6,
      oliver,
      incoming,
      CallOutcome.missed,
      now.subtract(const Duration(minutes: 55)),
    ),
    entry(
      5,
      sofia,
      outgoing,
      CallOutcome.answered,
      daysAgo(1, 18, 24),
      const Duration(minutes: 4, seconds: 32),
    ),
    entry(
      4,
      arjun,
      incoming,
      CallOutcome.answered,
      daysAgo(1, 12, 8),
      const Duration(minutes: 18, seconds: 12),
    ),
    entry(3, lena, outgoing, CallOutcome.noAnswer, daysAgo(2, 17, 45)),
    entry(
      2,
      maya,
      outgoing,
      CallOutcome.answered,
      daysAgo(3, 20, 36),
      const Duration(minutes: 8, seconds: 41),
    ),
    entry(1, oliver, outgoing, CallOutcome.busy, daysAgo(9, 11, 2)),
  ];
}
