import 'package:flutter/material.dart';

import '../contacts/contacts.dart';
import '../recents/recents.dart';
import '../ui/cidn_format.dart';
import '../ui/components.dart';
import 'contact_detail_screen.dart';
import 'contacts_screen.dart';

enum _Filter { all, missed, contacts }

/// Call history laid out after the Human Interface Guidelines: a large title
/// that collapses on scroll, a search field, a segmented filter and inset
/// grouped rows with 44pt targets.
class RecentsScreen extends StatefulWidget {
  const RecentsScreen({
    super.key,
    required this.recents,
    required this.contacts,
    required this.username,
    required this.onCall,
    this.onAvatar,
  });
  final RecentsController recents;
  final ContactsController contacts;
  final String username;
  final ValueChanged<String> onCall;
  final VoidCallback? onAvatar;

  @override
  State<RecentsScreen> createState() => _RecentsScreenState();
}

class _RecentsScreenState extends State<RecentsScreen> {
  final _search = TextEditingController();
  _Filter _filter = _Filter.all;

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
    if (widget.recents.records.isEmpty) {
      return (
        icon: Icons.history_rounded,
        title: 'No recent calls',
        body: 'Calls you make and receive on this phone appear here.',
      );
    }
    if (query.isNotEmpty) {
      return (
        icon: Icons.search_rounded,
        title: 'No results for â€œ${_search.text.trim()}â€',
        body: 'Check the spelling or search by CIDN.',
      );
    }
    return _filter == _Filter.missed
        ? (
            icon: Icons.phone_missed_rounded,
            title: 'No missed calls',
            body: null,
          )
        : (
            icon: Icons.person_outline_rounded,
            title: 'No calls with contacts',
            body: 'Calls with people youâ€™ve saved appear here.',
          );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.recents, widget.contacts]),
    builder: (context, _) {
      final query = _search.text.trim().toLowerCase();
      final digits = unformatCidn(query);
      final visible = widget.recents.records.where((record) {
        if (_filter == _Filter.missed && !record.missed) return false;
        if (_filter == _Filter.contacts &&
            widget.contacts.nameFor(record.cidn) == null) {
          return false;
        }
        if (query.isEmpty) return true;
        return _title(record).toLowerCase().contains(query) ||
            record.username.toLowerCase().contains(query) ||
            (digits.isNotEmpty && record.cidn.contains(digits));
      }).toList();
      final groups = <String, List<CallRecord>>{};
      for (final record in visible) {
        groups.putIfAbsent(_dayLabel(record.at), () => []).add(record);
      }
      return CustomScrollView(
        key: const ValueKey('recents-list'),
        slivers: [
          _LargeTitleBar(
            title: 'Recents',
            trailing: _AccountButton(
              name: widget.username,
              onTap: widget.onAvatar,
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
            sliver: SliverToBoxAdapter(
              child: Column(
                children: [
                  _SearchField(
                    fieldKey: const ValueKey('search-recents'),
                    controller: _search,
                    onChanged: (_) => setState(() {}),
                  ),
                  const SizedBox(height: 12),
                  _SegmentedFilter(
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
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
              sliver: SliverList.list(
                children: [
                  for (final entry in groups.entries) ...[
                    _GroupHeader(entry.key),
                    GroupCard(
                      indent: 68,
                      children: [
                        for (final record in entry.value)
                          _RecentRow(
                            key: ValueKey(
                              'recent-${record.cidn}-${record.at.millisecondsSinceEpoch}',
                            ),
                            record: record,
                            title: _title(record),
                            onTap: () => widget.onCall(record.cidn),
                            onInfo: () => _info(record),
                          ),
                      ],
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

/// Large title that hands over to a centred inline title, with a hairline,
/// once the content scrolls beneath the bar.
class _LargeTitleBar extends StatelessWidget {
  const _LargeTitleBar({required this.title, required this.trailing});
  final String title;
  final Widget trailing;

  static const _bar = 52.0, _large = 48.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return SliverAppBar(
      primary: false,
      pinned: true,
      automaticallyImplyLeading: false,
      toolbarHeight: _bar,
      collapsedHeight: _bar,
      expandedHeight: _bar + _large,
      backgroundColor: colors.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      actions: [trailing, const SizedBox(width: 8)],
      flexibleSpace: LayoutBuilder(
        builder: (context, box) {
          final open = ((box.maxHeight - _bar) / _large).clamp(0.0, 1.0);
          final inline = ((0.4 - open) / 0.4).clamp(0.0, 1.0);
          return Stack(
            fit: StackFit.expand,
            children: [
              Positioned(
                left: 20,
                right: 20,
                bottom: 4,
                child: Opacity(
                  opacity: open,
                  child: Semantics(
                    header: true,
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.headlineLarge?.copyWith(
                        fontSize: 34,
                        height: 41 / 34,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.2,
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                top: 0,
                left: 72,
                right: 72,
                height: _bar,
                child: ExcludeSemantics(
                  child: Opacity(
                    opacity: inline,
                    child: Center(
                      child: Text(
                        title,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: 0.5,
                child: ColoredBox(
                  color: colors.outlineVariant.withValues(alpha: inline),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _AccountButton extends StatelessWidget {
  const _AccountButton({required this.name, required this.onTap});
  final String name;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => Semantics(
    button: onTap != null,
    label: 'Account',
    child: InkResponse(
      onTap: onTap,
      radius: 22,
      child: SizedBox.square(
        dimension: 44,
        child: Center(
          child: ExcludeSemantics(child: PersonAvatar(name, radius: 16)),
        ),
      ),
    ),
  );
}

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
      borderRadius: BorderRadius.circular(10),
      borderSide: BorderSide.none,
    );
    return TextField(
      key: fieldKey,
      controller: controller,
      onChanged: onChanged,
      textInputAction: TextInputAction.search,
      style: Theme.of(context).textTheme.bodyLarge,
      decoration: InputDecoration(
        hintText: 'Search',
        isDense: true,
        filled: true,
        fillColor: colors.surfaceContainerHigh,
        contentPadding: const EdgeInsets.symmetric(vertical: 10),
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

/// Segmented control: one track, a sliding selection and equal segments.
class _SegmentedFilter extends StatelessWidget {
  const _SegmentedFilter({required this.value, required this.onChanged});
  final _Filter value;
  final ValueChanged<_Filter> onChanged;

  static const _items = [
    (_Filter.all, 'All'),
    (_Filter.missed, 'Missed'),
    (_Filter.contacts, 'Contacts'),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final still = MediaQuery.disableAnimationsOf(context);
    final index = _items.indexWhere((item) => item.$1 == value);
    return Container(
      height: 40,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(10),
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          final width = box.maxWidth / _items.length;
          return Stack(
            children: [
              AnimatedPositioned(
                duration: still
                    ? Duration.zero
                    : const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                left: index * width,
                top: 0,
                bottom: 0,
                width: width,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: dark
                        ? colors.surfaceContainerHighest
                        : colors.surfaceBright,
                    borderRadius: BorderRadius.circular(8),
                    boxShadow: dark
                        ? null
                        : [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: .08),
                              blurRadius: 6,
                              offset: const Offset(0, 2),
                            ),
                          ],
                  ),
                ),
              ),
              Row(
                children: [
                  for (final (filter, label) in _items)
                    Expanded(
                      child: Semantics(
                        button: true,
                        selected: filter == value,
                        child: InkWell(
                          key: ValueKey('filter-${filter.name}'),
                          borderRadius: BorderRadius.circular(8),
                          onTap: () => onChanged(filter),
                          child: Center(
                            child: Text(
                              label,
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: filter == value
                                    ? FontWeight.w600
                                    : FontWeight.w500,
                                color: colors.onSurface,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

class _GroupHeader extends StatelessWidget {
  const _GroupHeader(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 22, 16, 8),
    child: Semantics(
      header: true,
      child: Text(
        text,
        style: Theme.of(context).textTheme.titleSmall?.copyWith(
          color: Theme.of(context).colorScheme.onSurfaceVariant,
          fontWeight: FontWeight.w600,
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
  });
  final CallRecord record;
  final String title;
  final VoidCallback onTap;
  final VoidCallback onInfo;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final missed = record.missed;
    final detail = missed
        ? 'Missed'
        : record.answered
        ? formatTalkTime(record.seconds)
        : record.incoming
        ? 'Declined'
        : 'Not answered';
    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 60),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 4, 8),
          child: Row(
            children: [
              PersonAvatar(title, radius: 20, tint: avatarTint(record.cidn)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                        color: missed ? colors.error : colors.onSurface,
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
                          color: missed
                              ? colors.error
                              : colors.onSurfaceVariant,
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
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text(
                // The group header already names the day.
                _clock(record.at),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              IconButton(
                tooltip: 'Details for $title',
                onPressed: onInfo,
                color: colors.primary,
                constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                icon: const Icon(Icons.info_outline_rounded, size: 22),
              ),
            ],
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
              fontWeight: FontWeight.w700,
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
