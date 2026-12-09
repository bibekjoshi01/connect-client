import 'package:flutter/material.dart';

import '../contacts/contacts.dart';
import '../recents/recents.dart';
import '../ui/cidn_format.dart';
import '../ui/components.dart';
import 'contact_detail_screen.dart';
import 'contacts_screen.dart';

enum _Filter { all, missed }

/// Call history with Telegram-inspired tabs, flat rows and Android typography.
class RecentsScreen extends StatefulWidget {
  const RecentsScreen({
    super.key,
    required this.recents,
    required this.contacts,
    required this.onCall,
  });
  final RecentsController recents;
  final ContactsController contacts;
  final ValueChanged<String> onCall;

  @override
  State<RecentsScreen> createState() => _RecentsScreenState();
}

class _RecentsScreenState extends State<RecentsScreen> {
  final _search = TextEditingController();
  _Filter _filter = _Filter.all;
  bool _confirmingCall = false;
  final _selected = <CallRecord>{};
  bool _deleting = false;
  bool _confirmingDelete = false;

  Set<CallRecord> get _selection =>
      _selected.where(widget.recents.records.contains).toSet();

  void _toggleSelection(List<CallRecord> records) {
    if (_deleting || widget.recents.loading || widget.recents.error != null) {
      return;
    }
    setState(() {
      _selected.removeWhere(
        (record) => !widget.recents.records.contains(record),
      );
      if (records.every(_selected.contains)) {
        _selected.removeAll(records);
      } else {
        _selected.addAll(records);
      }
    });
  }

  void _clearSelection() => setState(_selected.clear);

  Future<void> _deleteSelected() async {
    final selected = _selection;
    if (_deleting || _confirmingDelete || selected.isEmpty) return;
    final recents = widget.recents;
    _confirmingDelete = true;
    try {
      final confirmed = await confirmAction(
        context,
        title: selected.length == 1 ? 'Delete Call?' : 'Delete Calls?',
        message:
            'Delete ${selected.length} selected '
            '${selected.length == 1 ? 'entry' : 'entries'} from this phone’s call history?',
        action: 'Delete',
      );
      if (!mounted || !confirmed || !identical(widget.recents, recents)) return;
      setState(() => _deleting = true);
      await recents.remove(selected);
      if (mounted && identical(widget.recents, recents)) {
        _clearSelection();
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
      }
    } on RecentsFailure catch (error) {
      if (mounted && identical(widget.recents, recents)) {
        showFeedback(context, error.message);
      }
    } finally {
      _confirmingDelete = false;
      if (mounted) setState(() => _deleting = false);
    }
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  String _title(CallRecord record) =>
      widget.contacts.nameFor(record.cidn) ??
      (record.username.isNotEmpty
          ? '@${record.username}'
          : formatCidn(record.cidn));

  Future<void> _confirmCall(CallRecord record) async {
    if (_confirmingCall || _deleting || _selection.isNotEmpty) return;
    _confirmingCall = true;
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('Call ${_title(record)}?'),
          content: Text(formatCidn(record.cidn)),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton.icon(
              key: const ValueKey('confirm-recent-call'),
              onPressed: () => Navigator.pop(context, true),
              icon: const Icon(Icons.call_outlined),
              label: const Text('Call'),
            ),
          ],
        ),
      );
      if (confirmed == true && mounted) widget.onCall(record.cidn);
    } finally {
      _confirmingCall = false;
    }
  }

  void _info(CallRecord record) {
    final name = widget.contacts.nameFor(record.cidn);
    if (name != null) {
      openContact(
        context,
        contact: Contact(cidn: record.cidn, name: name),
        contacts: widget.contacts,
        recents: widget.recents,
        onCall: widget.onCall,
      );
    } else if (!widget.contacts.loading &&
        !widget.contacts.busy &&
        widget.contacts.error == null) {
      editContact(context, widget.contacts, cidn: record.cidn);
    }
  }

  ({IconData icon, String title, String? body}) _emptyState(String query) {
    if (query.isNotEmpty) {
      return (
        icon: Icons.search_rounded,
        title: 'No Results',
        body: 'Try a different name or CIDN.',
      );
    }
    if (_filter == _Filter.missed) {
      return (
        icon: Icons.phone_missed_rounded,
        title: 'No Missed Calls',
        body: null,
      );
    }
    return (
      icon: Icons.history_rounded,
      title: 'No Recent Calls',
      body: 'Calls you make and receive on this phone appear here.',
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.recents, widget.contacts]),
    builder: (context, _) {
      final colors = Theme.of(context).colorScheme;
      final selected = _selection;
      final selecting = selected.isNotEmpty;
      final query = _search.text.trim().toLowerCase();
      final digits = unformatCidn(query);
      bool matches(CallRecord record) {
        if (_filter == _Filter.missed && !record.missed) return false;
        if (query.isEmpty) return true;
        return _title(record).toLowerCase().contains(query) ||
            record.username.toLowerCase().contains(query) ||
            (digits.isNotEmpty && record.cidn.contains(digits));
      }

      // Group the actual timeline first: filtering out another caller must not
      // turn two separate runs into one combined row.
      final visible = _consecutiveCalls(widget.recents.records)
          .map((run) => run.where(matches).toList())
          .where((run) => run.isNotEmpty)
          .toList();
      final groups = <String, List<List<CallRecord>>>{};
      for (final run in visible) {
        groups.putIfAbsent(_dayLabel(run.first.at), () => []).add(run);
      }
      return CustomScrollView(
        key: const ValueKey('recents-list'),
        slivers: [
          SliverAppBar(
            primary: false,
            pinned: true,
            automaticallyImplyLeading: false,
            centerTitle: false,
            titleSpacing: selecting ? 0 : 20,
            leading: selecting
                ? IconButton(
                    key: const ValueKey('cancel-recent-selection'),
                    tooltip: 'Cancel selection',
                    onPressed: _deleting ? null : _clearSelection,
                    icon: const Icon(Icons.close_rounded),
                  )
                : null,
            title: Text(
              selecting ? '${selected.length} selected' : 'Recents',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            actions: [
              if (selecting)
                IconButton(
                  key: const ValueKey('delete-selected-recents'),
                  tooltip: 'Delete selected calls',
                  color: colors.error,
                  disabledColor: colors.error.withValues(alpha: .38),
                  onPressed: _deleting ? null : _deleteSelected,
                  icon: _deleting
                      ? SizedBox.square(
                          dimension: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: colors.error,
                          ),
                        )
                      : const Icon(Icons.delete_outline_rounded),
                ),
              if (selecting) const SizedBox(width: 8),
            ],
          ),
          SliverToBoxAdapter(
            child: Material(
              color: colors.surfaceContainerLow,
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                    child: _SearchField(
                      fieldKey: const ValueKey('search-recents'),
                      controller: _search,
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                  _CallFilters(
                    value: _filter,
                    onChanged: (filter) => setState(() => _filter = filter),
                  ),
                ],
              ),
            ),
          ),
          if (widget.recents.loading)
            const SliverFillRemaining(
              hasScrollBody: false,
              child: Center(child: CircularProgressIndicator()),
            )
          else if (widget.recents.error != null)
            SliverFillRemaining(
              hasScrollBody: false,
              child: _Empty(
                icon: Icons.error_outline_rounded,
                title: widget.recents.error!,
                action: TextButton(
                  onPressed: widget.recents.load,
                  child: const Text('Try again'),
                ),
              ),
            )
          else if (visible.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Builder(
                builder: (context) {
                  final empty = _emptyState(query);
                  return _Empty(
                    icon: empty.icon,
                    title: empty.title,
                    body: empty.body,
                  );
                },
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.only(bottom: 24),
              sliver: SliverList.list(
                children: [
                  for (final entry in groups.entries) ...[
                    _GroupHeader(entry.key),
                    Material(
                      color: colors.surfaceContainerLow,
                      child: Column(
                        children: [
                          for (final (index, run) in entry.value.indexed) ...[
                            if (index > 0) const Divider(height: 1, indent: 80),
                            _RecentRow(
                              key: ValueKey(
                                'recent-${run.first.cidn}-${run.first.at.millisecondsSinceEpoch}',
                              ),
                              record: run.first,
                              title: _title(run.first),
                              count: run.length,
                              selecting: selecting,
                              selected: run.every(selected.contains)
                                  ? true
                                  : run.any(selected.contains)
                                  ? null
                                  : false,
                              onLongPress: () => _toggleSelection(run),
                              onTap: _deleting
                                  ? null
                                  : selecting
                                  ? () => _toggleSelection(run)
                                  : () => _confirmCall(run.first),
                              onInfo: () => _info(run.first),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
        ],
      );
    },
  );
}

List<List<CallRecord>> _consecutiveCalls(List<CallRecord> records) {
  final runs = <List<CallRecord>>[];
  for (final record in records) {
    if (runs.isNotEmpty && runs.last.first.cidn == record.cidn) {
      runs.last.add(record);
    } else {
      runs.add([record]);
    }
  }
  return runs;
}

String _dayLabel(DateTime at) {
  final now = DateTime.now();
  final days = DateTime(
    now.year,
    now.month,
    now.day,
  ).difference(DateTime(at.year, at.month, at.day)).inDays;
  if (days == 0) return 'Today';
  if (days == 1) return 'Yesterday';
  return formatCallTime(at, now: now);
}

String _clock(DateTime at) =>
    formatCallTime(at, now: DateTime(at.year, at.month, at.day, 23, 59));

class _SearchField extends StatelessWidget {
  const _SearchField({
    required this.fieldKey,
    required this.controller,
    required this.onChanged,
  });
  final Key fieldKey;
  final TextEditingController controller;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final shape = OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide.none,
    );
    return TextField(
      key: fieldKey,
      controller: controller,
      onChanged: onChanged,
      textInputAction: TextInputAction.search,
      style: Theme.of(context).textTheme.bodyLarge,
      decoration: InputDecoration(
        hintText: 'Search Calls',
        isDense: true,
        filled: true,
        fillColor: colors.surfaceContainerHigh,
        contentPadding: const EdgeInsets.symmetric(vertical: 12),
        border: shape,
        enabledBorder: shape,
        focusedBorder: shape,
        prefixIcon: Icon(
          Icons.search_rounded,
          size: 20,
          color: colors.onSurfaceVariant,
        ),
        prefixIconConstraints: const BoxConstraints(minWidth: 36),
        suffixIcon: controller.text.isEmpty
            ? null
            : IconButton(
                tooltip: 'Clear search',
                onPressed: () {
                  controller.clear();
                  onChanged('');
                },
                icon: Icon(
                  Icons.cancel_rounded,
                  size: 18,
                  color: colors.onSurfaceVariant,
                ),
              ),
        suffixIconConstraints: const BoxConstraints(
          minWidth: 44,
          minHeight: 36,
        ),
      ),
    );
  }
}

/// Equal-width call filters with the active tab marked by a blue underline.
class _CallFilters extends StatelessWidget {
  const _CallFilters({required this.value, required this.onChanged});
  final _Filter value;
  final ValueChanged<_Filter> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final still = MediaQuery.disableAnimationsOf(context);
    return SizedBox(
      height: MediaQuery.textScalerOf(context).scale(20) + 24,
      child: Row(
        children: [
          for (final (filter, label) in const [
            (_Filter.all, 'All'),
            (_Filter.missed, 'Missed'),
          ])
            Expanded(
              child: Semantics(
                button: true,
                selected: filter == value,
                child: InkWell(
                  key: ValueKey('filter-${filter.name}'),
                  onTap: () => onChanged(filter),
                  child: Column(
                    children: [
                      Expanded(
                        child: Center(
                          child: Text(
                            label,
                            style: theme.textTheme.titleSmall?.copyWith(
                              color: filter == value
                                  ? colors.primary
                                  : colors.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),
                      AnimatedContainer(
                        duration: still
                            ? Duration.zero
                            : const Duration(milliseconds: 180),
                        height: 3,
                        width: 48,
                        decoration: BoxDecoration(
                          color: filter == value
                              ? colors.primary
                              : Colors.transparent,
                          borderRadius: const BorderRadius.vertical(
                            top: Radius.circular(3),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _GroupHeader extends StatelessWidget {
  const _GroupHeader(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 20, 20, 10),
    child: Semantics(
      header: true,
      child: Text(
        text,
        style: Theme.of(context).textTheme.titleSmall?.copyWith(
          color: Theme.of(context).colorScheme.primary,
          fontWeight: FontWeight.w500,
        ),
      ),
    ),
  );
}

class _RecentRow extends StatelessWidget {
  const _RecentRow({
    super.key,
    required this.record,
    required this.title,
    required this.onTap,
    required this.onInfo,
    required this.onLongPress,
    required this.selecting,
    required this.selected,
    required this.count,
  });
  final CallRecord record;
  final String title;
  final VoidCallback? onTap;
  final VoidCallback onInfo;
  final VoidCallback onLongPress;
  final bool selecting;
  final bool? selected;
  final int count;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final missed = record.missed;
    final stackTime =
        MediaQuery.sizeOf(context).width < 360 ||
        MediaQuery.textScalerOf(context).scale(14) > 21;
    final time = Text(
      _clock(record.at),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: theme.textTheme.bodySmall?.copyWith(
        color: colors.onSurfaceVariant,
      ),
    );
    final titleStyle = theme.textTheme.titleMedium?.copyWith(
      fontWeight: FontWeight.w500,
      color: missed ? colors.error : colors.onSurface,
    );
    final detail = missed
        ? 'Missed'
        : record.answered
        ? formatTalkTime(record.seconds)
        : record.incoming
        ? 'Declined'
        : 'Not answered';
    return Semantics(
      selected: selecting ? selected : null,
      child: Material(
        color: selected != false ? colors.primaryContainer : Colors.transparent,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 76),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 4, 12),
              child: Row(
                children: [
                  if (selecting)
                    SizedBox.square(
                      dimension: 48,
                      child: Checkbox(
                        value: selected,
                        tristate: true,
                        onChanged: onTap == null ? null : (_) => onTap!(),
                      ),
                    )
                  else
                    PersonAvatar(
                      title,
                      radius: 24,
                      tint: avatarTint(record.cidn),
                    ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        LayoutBuilder(
                          builder: (context, space) => Wrap(
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: titleStyle,
                              ),
                              if (count > 1)
                                ConstrainedBox(
                                  constraints: BoxConstraints(
                                    maxWidth: space.maxWidth,
                                  ),
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(' ($count)', style: titleStyle),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 2),
                        Row(
                          children: [
                            Icon(
                              missed
                                  ? Icons.phone_missed_rounded
                                  : record.incoming
                                  ? Icons.south_west_rounded
                                  : Icons.north_east_rounded,
                              size: 14,
                              color: missed ? colors.error : colors.tertiary,
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                detail,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: colors.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ],
                        ),
                        if (stackTime) ...[const SizedBox(height: 2), time],
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (!stackTime) time,
                  if (!selecting)
                    IconButton(
                      tooltip: 'Details for $title',
                      onPressed: onInfo,
                      color: colors.primary,
                      constraints: const BoxConstraints(
                        minWidth: 44,
                        minHeight: 44,
                      ),
                      icon: const Icon(Icons.info_outline_rounded, size: 22),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({
    required this.icon,
    required this.title,
    this.body,
    this.action,
  });
  final IconData icon;
  final String title;
  final String? body;
  final Widget? action;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(40, 24, 40, 64),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 44, color: colors.onSurfaceVariant),
          const SizedBox(height: 14),
          Text(
            title,
            textAlign: TextAlign.center,
            style: theme.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w500,
            ),
          ),
          if (body != null) ...[
            const SizedBox(height: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 280),
              child: SupportingText(body!, center: true),
            ),
          ],
          if (action != null) ...[const SizedBox(height: 8), action!],
        ],
      ),
    );
  }
}
