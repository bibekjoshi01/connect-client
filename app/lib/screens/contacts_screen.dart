import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app/connect_scope.dart';
import '../models/call_log.dart';
import '../models/connect_store.dart';
import '../models/contact.dart';
import '../ui/app_theme.dart';
import '../ui/components.dart';
import 'call_preview_screen.dart';
import 'contact_form_screen.dart';

/// A stable avatar tint per CIDN.
int contactTint(String cidn) =>
    cidn.codeUnits.fold(0, (sum, unit) => sum + unit);

void openContact(BuildContext context, Contact contact) => Navigator.of(context)
    .push<void>(
      MaterialPageRoute(builder: (_) => ContactScreen(contact: contact)),
    );

/// Opens the saved contact for [cidn], or offers to add it.
void openContactFor(BuildContext context, String cidn) {
  final contact = ConnectScope.storeOf(context).contactFor(cidn);
  if (contact != null) {
    openContact(context, contact);
  } else {
    openContactForm(context, initialCidn: cidn);
  }
}

/// Contacts saved on this device, in alphabetical sections with search.
class ContactsScreen extends StatefulWidget {
  const ContactsScreen({super.key});
  @override
  State<ContactsScreen> createState() => _ContactsScreenState();
}

class _ContactsScreenState extends State<ContactsScreen> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final store = ConnectScope.storeOf(context);
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final contacts = store.searchContacts(_query);
        final sections = <String, List<Contact>>{};
        for (final contact in contacts) {
          final first = contact.name.characters.first.toUpperCase();
          final letter = RegExp(r'[A-Z]').hasMatch(first) ? first : '#';
          sections.putIfAbsent(letter, () => []).add(contact);
        }
        return PageContent(
          key: const ValueKey('contacts'),
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Expanded(child: PageHeading('Contacts')),
                IconButton(
                  key: const ValueKey('add-contact'),
                  tooltip: 'Add contact',
                  icon: const Icon(CupertinoIcons.add),
                  onPressed: () => openContactForm(context),
                ),
              ],
            ),
            CupertinoSearchTextField(
              key: const ValueKey('contacts-search'),
              placeholder: 'Search name or CIDN',
              onChanged: (value) => setState(() => _query = value),
            ),
            if (store.contacts.isEmpty)
              const EmptyMessage(
                icon: CupertinoIcons.person_2,
                title: 'No contacts yet',
                message: 'Add people by their CIDN to call them quickly.',
              )
            else if (contacts.isEmpty)
              const EmptyMessage(
                icon: CupertinoIcons.search,
                title: 'No results',
                message: 'Try a different name or number.',
              ),
            for (final section in sections.entries) ...[
              SectionLabel(section.key),
              SurfaceCard(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    for (final (index, contact) in section.value.indexed) ...[
                      if (index > 0) const Divider(indent: 70, height: .5),
                      ContactRow(
                        contact: contact,
                        onTap: () => openContact(context, contact),
                      ),
                    ],
                  ],
                ),
              ),
            ],
            const SizedBox(height: 12),
            SupportingText(
              'Contacts are saved on this device only and are cleared when you log out or restart the app.',
              center: true,
            ),
          ],
        );
      },
    );
  }
}

class ContactRow extends StatelessWidget {
  const ContactRow({
    super.key,
    required this.contact,
    required this.onTap,
    this.trailing,
  });
  final Contact contact;
  final VoidCallback onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ListTile(
      key: ValueKey('contact-${contact.cidn}'),
      minTileHeight: 58,
      leading: PersonAvatar(
        contact.name,
        radius: 20,
        tint: contactTint(contact.cidn),
      ),
      title: Text(contact.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: contact.blocked ? const Text('Blocked') : null,
      trailing:
          trailing ??
          (contact.favorite
              ? Icon(
                  CupertinoIcons.star_fill,
                  size: 16,
                  color: colors.onSurfaceVariant,
                  semanticLabel: 'Favorite',
                )
              : null),
      onTap: onTap,
    );
  }
}

class ContactScreen extends StatelessWidget {
  const ContactScreen({super.key, required this.contact});
  final Contact contact;

  Future<void> _delete(BuildContext context, ConnectStore store) async {
    final confirmed = await confirmAction(
      context,
      title: 'Delete ${contact.name}?',
      message: 'This removes the contact from this device.',
      action: 'Delete',
    );
    if (!confirmed || !context.mounted) return;
    store.deleteContact(contact);
    Navigator.pop(context);
  }

  Future<void> _copy(BuildContext context) async {
    try {
      await Clipboard.setData(ClipboardData(text: contact.cidn));
      if (context.mounted) showFeedback(context, 'CIDN copied');
    } on PlatformException {
      if (context.mounted) showFeedback(context, 'Could not copy the CIDN.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = ConnectScope.storeOf(context);
    final colors = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final calls = store.callLog
            .where((entry) => entry.cidn == contact.cidn)
            .take(5)
            .toList();
        return Scaffold(
          backgroundColor: colors.surfaceContainerLowest,
          appBar: AppBar(
            backgroundColor: colors.surfaceContainerLowest,
            actions: [
              TextButton(
                key: const ValueKey('edit-contact'),
                onPressed: () => openContactForm(context, contact: contact),
                child: const Text('Edit'),
              ),
              const SizedBox(width: 8),
            ],
          ),
          body: SafeArea(
            child: PageContent(
              children: [
                Center(
                  child: PersonAvatar(
                    contact.name,
                    radius: 44,
                    tint: contactTint(contact.cidn),
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  contact.name,
                  key: const ValueKey('contact-name'),
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.headlineMedium,
                ),
                const SizedBox(height: 4),
                SelectableText(
                  contact.cidn,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                    color: colors.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(height: 20),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 12,
                  children: [
                    _QuickAction(
                      actionKey: const ValueKey('call-contact'),
                      icon: CupertinoIcons.phone_fill,
                      label: 'Call',
                      color: AppTheme.callColor,
                      onTap: contact.blocked
                          ? null
                          : () => placeCall(context, contact.cidn),
                    ),
                    _QuickAction(
                      actionKey: const ValueKey('favorite-contact'),
                      icon: contact.favorite
                          ? CupertinoIcons.star_fill
                          : CupertinoIcons.star,
                      label: contact.favorite ? 'Favorite' : 'Add favorite',
                      onTap: contact.blocked
                          ? null
                          : () => store.setFavorite(contact, !contact.favorite),
                    ),
                    _QuickAction(
                      actionKey: const ValueKey('copy-contact'),
                      icon: CupertinoIcons.doc_on_doc,
                      label: 'Copy CIDN',
                      onTap: () => _copy(context),
                    ),
                  ],
                ),
                if (calls.isNotEmpty) ...[
                  const SectionLabel('Recent calls'),
                  SurfaceCard(
                    padding: EdgeInsets.zero,
                    child: Column(
                      children: [
                        for (final (index, entry) in calls.indexed) ...[
                          if (index > 0) const Divider(indent: 16, height: .5),
                          ListTile(
                            dense: true,
                            title: Text(callOutcomeLabel(entry)),
                            subtitle: Text(
                              '${entry.direction == CallDirection.incoming ? 'Incoming' : 'Outgoing'} · '
                              '${MaterialLocalizations.of(context).formatShortDate(entry.startedAt)}',
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 24),
                SurfaceCard(
                  padding: EdgeInsets.zero,
                  child: Column(
                    children: [
                      ListTile(
                        key: const ValueKey('block-contact'),
                        title: Text(
                          contact.blocked
                              ? 'Unblock this contact'
                              : 'Block this contact',
                          style: TextStyle(color: colors.error),
                        ),
                        subtitle: contact.blocked
                            ? null
                            : const Text(
                                'Hides their calls from Recents on this device.',
                              ),
                        onTap: () =>
                            store.setBlocked(contact, !contact.blocked),
                      ),
                      const Divider(indent: 16, height: .5),
                      ListTile(
                        key: const ValueKey('delete-contact'),
                        title: Text(
                          'Delete contact',
                          style: TextStyle(color: colors.error),
                        ),
                        onTap: () => _delete(context, store),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

String callOutcomeLabel(CallLogEntry entry) => switch (entry.outcome) {
  CallOutcome.answered => formatLogDuration(entry.duration),
  CallOutcome.missed => 'Missed',
  CallOutcome.declined => 'Declined',
  CallOutcome.noAnswer => 'No answer',
  CallOutcome.busy => 'Busy',
  CallOutcome.failed => 'Couldn’t connect',
  CallOutcome.notConnected => 'Not connected',
};

class _QuickAction extends StatelessWidget {
  const _QuickAction({
    required this.actionKey,
    required this.icon,
    required this.label,
    required this.onTap,
    this.color,
  });
  final Key actionKey;
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Expanded(
      child: Material(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: actionKey,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 6),
            child: Column(
              children: [
                Icon(
                  icon,
                  color: onTap == null
                      ? colors.onSurfaceVariant.withValues(alpha: .4)
                      : color ?? colors.primary,
                ),
                const SizedBox(height: 6),
                Text(
                  label,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: onTap == null
                        ? colors.onSurfaceVariant.withValues(alpha: .4)
                        : color ?? colors.primary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
