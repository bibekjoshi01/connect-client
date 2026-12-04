enum CallDirection { outgoing, incoming }

enum CallOutcome {
  answered,
  missed,
  declined,
  noAnswer,
  busy,
  failed,
  notConnected,
}

class CallLogEntry {
  const CallLogEntry({
    required this.id,
    required this.cidn,
    required this.direction,
    required this.outcome,
    required this.startedAt,
    this.duration = Duration.zero,
  });

  final int id;
  final String cidn;
  final CallDirection direction;
  final CallOutcome outcome;
  final DateTime startedAt;
  final Duration duration;

  bool get isMissed => outcome == CallOutcome.missed;
}

/// Consecutive similar calls shown as one row, e.g. "Maya Chen (2)".
class CallLogGroup {
  CallLogGroup(this.entries) : assert(entries.isNotEmpty);

  final List<CallLogEntry> entries;

  CallLogEntry get latest => entries.first;
  int get count => entries.length;
}

/// Merges consecutive entries with the same CIDN, direction and outcome on
/// the same calendar day. Input and output are newest first.
List<CallLogGroup> groupCallLog(List<CallLogEntry> newestFirst) {
  final groups = <CallLogGroup>[];
  for (final entry in newestFirst) {
    final last = groups.isEmpty ? null : groups.last.latest;
    if (last != null &&
        last.cidn == entry.cidn &&
        last.direction == entry.direction &&
        last.outcome == entry.outcome &&
        _sameDay(last.startedAt, entry.startedAt)) {
      groups.last.entries.add(entry);
    } else {
      groups.add(CallLogGroup([entry]));
    }
  }
  return groups;
}

const _weekdays = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];
const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

bool _sameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

/// Section heading for a call, by calendar day relative to [now].
String sectionLabel(DateTime when, DateTime now) {
  final days = DateTime.utc(
    now.year,
    now.month,
    now.day,
  ).difference(DateTime.utc(when.year, when.month, when.day)).inDays;
  if (days == 0) return 'Today';
  if (days == 1) return 'Yesterday';
  if (days > 1 && days < 7) return _weekdays[when.weekday - 1];
  final date = '${when.day} ${_months[when.month - 1]}';
  return when.year == now.year ? date : '$date ${when.year}';
}

String _two(int value) => value.toString().padLeft(2, '0');

/// Live call timer: `mm:ss`, or `h:mm:ss` from one hour.
String formatCallTimer(Duration d) {
  final minutes = d.inMinutes.remainder(60);
  final seconds = d.inSeconds.remainder(60);
  return d.inHours > 0
      ? '${d.inHours}:${_two(minutes)}:${_two(seconds)}'
      : '${_two(d.inMinutes)}:${_two(seconds)}';
}

/// Call history duration, e.g. `45 sec`, `4 min 32 sec`, `1 h 02 min`.
String formatLogDuration(Duration d) {
  if (d.inHours > 0) {
    return '${d.inHours} h ${_two(d.inMinutes.remainder(60))} min';
  }
  if (d.inMinutes > 0) {
    return '${d.inMinutes} min ${_two(d.inSeconds.remainder(60))} sec';
  }
  return '${d.inSeconds} sec';
}
