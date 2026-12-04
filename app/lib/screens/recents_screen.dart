import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../app/connect_scope.dart';
import '../models/call_log.dart';
import '../models/connect_store.dart';
import '../models/contact.dart';
import '../ui/components.dart';
import 'call_preview_screen.dart';
import 'contacts_screen.dart';

/// Call history grouped by day, with a missed filter and swipe to delete.
class RecentsScreen extends StatefulWidget {
  const RecentsScreen({super.key, this.clock = DateTime.now});
  final DateTime Function() clock;
  @override
  State<RecentsScreen> createState() => _RecentsScreenState();
}

class _RecentsScreenState extends State<RecentsScreen> {
  bool _missedOnly = false;

  Future<void> _clear(ConnectStore store) async {
    final clear = await confirmAction(
      context,
      title: 'Clear call history?',
      message: 'All calls are removed from this device.',
      action: 'Clear',
    );
    if (clear) store.clearCallLog();
  }

  void _remove(ConnectStore store, CallLogGroup group) {
    final removed = store.removeCallEntries(group.entries.map((e) => e.id));
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: const Text('Call removed'),
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () => store.restoreCallEntries(removed),
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final store = ConnectScope.storeOf(context);
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final visible = store.visibleLog;
        final groups = groupCallLog(
          visible.where((e) => !_missedOnly || e.isMissed).toList(),
        );
        final now = widget.clock();
        final sections = <String, List<CallLogGroup>>{};
        for (final group in groups) {
          sections
              .putIfAbsent(sectionLabel(group.latest.startedAt, now), () => [])
              .add(group);
        }
        return PageContent(
          key: const ValueKey('recents'),
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Expanded(child: PageHeading('Recents')),
                if (visible.isNotEmpty)
                  TextButton(
                    key: const ValueKey('clear-history'),
                    onPressed: () => _clear(store),
                    child: const Text('Clear'),
                  ),
              ],
            ),
            CupertinoSlidingSegmentedControl<bool>(
              key: const ValueKey('recents-filter'),
              groupValue: _missedOnly,
              onValueChanged: (value) =>
                  setState(() => _missedOnly = value ?? false),
              children: const {
                false: Padding(
                  padding: EdgeInsets.symmetric(vertical: 6),
                  child: Text('All', key: ValueKey('filter-all')),
                ),
                true: Padding(
                  padding: EdgeInsets.symmetric(vertical: 6),
                  child: Text('Missed', key: ValueKey('filter-missed')),
                ),
              },
            ),
            if (visible.isEmpty)
              const EmptyMessage(
                icon: CupertinoIcons.clock,
                title: 'No calls yet',
                message: 'Calls you make and receive will appear here.',
              )
            else if (groups.isEmpty)
              const EmptyMessage(
                icon: CupertinoIcons.phone_down,
                title: 'No missed calls',
                message: 'You’re all caught up.',
              ),
            for (final section in sections.entries) ...[
              SectionLabel(section.key),
              SurfaceCard(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    for (final (index, group) in section.value.indexed) ...[
                      if (index > 0) const Divider(indent: 70, height: .5),
                      _RecentRow(
                        group: group,
                        contact: store.contactFor(group.latest.cidn),
                        onCall: () => placeCall(context, group.latest.cidn),
                        onInfo: () =>
                            openContactFor(context, group.latest.cidn),
                        onDismissed: () => _remove(store, group),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

class _RecentRow extends StatelessWidget {
  const _RecentRow({
    required this.group,
    required this.contact,
    required this.onCall,
    required this.onInfo,
    required this.onDismissed,
  });
  final CallLogGroup group;
  final Contact? contact;
  final VoidCallback onCall;
  final VoidCallback onInfo;
  final VoidCallback onDismissed;

  @override
  Widget build(BuildContext context) {
    final latest = group.latest;
    final colors = Theme.of(context).colorScheme;
    final name = contact?.name ?? latest.cidn;
    final incoming = latest.direction == CallDirection.incoming;
    final time = MaterialLocalizations.of(context).formatTimeOfDay(
      TimeOfDay.fromDateTime(latest.startedAt),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );
    return Dismissible(
      key: ValueKey('recent-${latest.id}'),
      direction: DismissDirection.endToStart,
      onDismissed: (_) => onDismissed(),
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 24),
        color: colors.error,
        child: Icon(CupertinoIcons.delete, color: colors.onError),
      ),
      child: ListTile(
        minTileHeight: 58,
        onTap: onCall,
        leading: PersonAvatar(
          contact?.name ?? '#',
          radius: 20,
          tint: contactTint(latest.cidn),
        ),
        title: Text(
          group.count > 1 ? '$name (${group.count})' : name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: latest.isMissed ? colors.error : colors.onSurface,
          ),
        ),
        subtitle: Row(
          children: [
            Icon(
              incoming
                  ? CupertinoIcons.phone_arrow_down_left
                  : CupertinoIcons.phone_arrow_up_right,
              size: 14,
              color: colors.onSurfaceVariant,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                '${callOutcomeLabel(latest)} · $time',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        trailing: IconButton(
          key: ValueKey('recent-info-${latest.id}'),
          tooltip: contact == null ? 'Add contact' : 'Contact details',
          icon: Icon(CupertinoIcons.info, color: colors.primary),
          onPressed: onInfo,
        ),
      ),
    );
  }
}
