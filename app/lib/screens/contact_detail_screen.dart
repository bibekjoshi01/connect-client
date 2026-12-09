import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../contacts/contacts.dart';
import '../recents/recents.dart';
import '../ui/cidn_format.dart';
import '../ui/components.dart';
import 'contacts_screen.dart';

Future<void> openContact(
  BuildContext context, {
  required Contact contact,
  required ContactsController contacts,
  required RecentsController recents,
  required ValueChanged<String> onCall,
}) => Navigator.of(context).push<void>(
  MaterialPageRoute(
    builder: (_) => ContactDetailScreen(
      cidn: contact.cidn,
      contacts: contacts,
      recents: recents,
      onCall: onCall,
    ),
  ),
);

class ContactDetailScreen extends StatefulWidget {
  const ContactDetailScreen({
    super.key,
    required this.cidn,
    required this.contacts,
    required this.recents,
    required this.onCall,
  });
  final String cidn;
  final ContactsController contacts;
  final RecentsController recents;
  final ValueChanged<String> onCall;

  @override
  State<ContactDetailScreen> createState() => _ContactDetailScreenState();
}

class _ContactDetailScreenState extends State<ContactDetailScreen> {
  bool _busy = false;

  bool get _ready =>
      !_busy &&
      !widget.contacts.loading &&
      !widget.contacts.busy &&
      widget.contacts.error == null;

  Contact? get _contact {
    for (final contact in widget.contacts.contacts) {
      if (contact.cidn == widget.cidn) return contact;
    }
    return null;
  }

  void _call() {
    widget.onCall(widget.cidn);
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.cidn));
    if (mounted) showFeedback(context, 'CIDN copied');
  }

  Future<void> _delete() async {
    if (!_ready) return;
    final confirmed = await confirmAction(
      context,
      title: 'Delete Contact?',
      message: 'Remove this saved contact from this account on your phone?',
      action: 'Delete Contact',
    );
    if (!mounted || !confirmed) return;
    setState(() => _busy = true);
    try {
      await widget.contacts.remove(widget.cidn);
      if (mounted) Navigator.pop(context);
    } on ContactsFailure catch (error) {
      if (mounted) showFeedback(context, error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.contacts, widget.recents]),
    builder: (context, _) {
      final contact = _contact;
      if (contact == null) {
        return Scaffold(
          appBar: AppBar(),
          body: const Center(child: Text('This contact no longer exists.')),
        );
      }
      final theme = Theme.of(context);
      final colors = theme.colorScheme;
      final records = widget.recents.forCidn(contact.cidn);
      final history = records.take(5).toList();
      final username = records
          .map((r) => r.username)
          .firstWhere((u) => u.isNotEmpty, orElse: () => '');
      final nameStyle =
          theme.appBarTheme.titleTextStyle ?? theme.textTheme.titleLarge!;
      final usernameStyle = theme.textTheme.bodySmall!;
      final textScaler = MediaQuery.textScalerOf(context);
      final titleHeight =
          textScaler.scale(nameStyle.fontSize!) * (nameStyle.height ?? 1.2) +
          (username.isEmpty
              ? 0
              : textScaler.scale(usernameStyle.fontSize!) *
                    (usernameStyle.height ?? 1.2)) +
          12;
      return Scaffold(
        appBar: AppBar(
          toolbarHeight: titleHeight.clamp(kToolbarHeight, double.infinity),
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                contact.name,
                key: const ValueKey('contact-detail-name'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: nameStyle,
              ),
              if (username.isNotEmpty)
                Text(
                  '@$username',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: usernameStyle.copyWith(color: colors.onSurfaceVariant),
                ),
            ],
          ),
          leading: IconButton(
            tooltip: 'Back',
            icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 22),
            onPressed: () => Navigator.maybePop(context),
          ),
          actions: [
            IconButton(
              key: const ValueKey('call-contact-detail'),
              tooltip: 'Call',
              onPressed: _busy ? null : _call,
              icon: const Icon(Icons.call_outlined),
            ),
            IconButton(
              key: const ValueKey('edit-contact'),
              tooltip: 'Edit',
              onPressed: _ready
                  ? () =>
                        editContact(context, widget.contacts, contact: contact)
                  : null,
              icon: const Icon(Icons.edit_outlined),
            ),
            const SizedBox(width: 8),
          ],
        ),
        body: SafeArea(
          top: false,
          child: PageContent(
            padding: const EdgeInsets.fromLTRB(16, 32, 16, 32),
            children: [
              Center(
                child: PersonAvatar(
                  contact.name,
                  radius: 54,
                  tint: avatarTint(contact.cidn),
                ),
              ),
              const SizedBox(height: 22),
              SurfaceCard(
                padding: EdgeInsets.zero,
                child: ListTile(
                  minTileHeight: 66,
                  contentPadding: const EdgeInsets.fromLTRB(20, 0, 8, 0),
                  leading: Icon(
                    Icons.call_outlined,
                    color: colors.onSurfaceVariant,
                  ),
                  title: Text(formatCidn(contact.cidn)),
                  subtitle: const Text('CIDN'),
                  trailing: IconButton(
                    tooltip: 'Copy CIDN',
                    color: colors.primary,
                    onPressed: _copy,
                    icon: const Icon(Icons.copy_rounded, size: 22),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              GroupCard(
                indent: 58,
                children: [
                  ListTile(
                    key: const ValueKey('delete-contact'),
                    minTileHeight: 52,
                    enabled: _ready,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                    iconColor: colors.error,
                    textColor: colors.error,
                    leading: const Icon(Icons.delete_outline_rounded),
                    title: const Text('Delete Contact'),
                    onTap: _delete,
                  ),
                ],
              ),
              if (history.isNotEmpty) ...[
                const SizedBox(height: 12),
                SurfaceCard(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Recent Calls',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: colors.onSurfaceVariant,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      for (final record in history)
                        Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: Row(
                            children: [
                              Icon(
                                record.missed
                                    ? Icons.phone_missed_rounded
                                    : record.incoming
                                    ? Icons.south_west_rounded
                                    : Icons.north_east_rounded,
                                size: 16,
                                color: record.missed
                                    ? colors.error
                                    : colors.onSurfaceVariant,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  record.missed
                                      ? 'Missed'
                                      : '${record.incoming ? 'Incoming' : 'Outgoing'}'
                                            ' · ${record.answered ? formatTalkTime(record.seconds) : 'not answered'}',
                                  style: theme.textTheme.bodyLarge,
                                ),
                              ),
                              Text(
                                formatCallTime(record.at),
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colors.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    },
  );
}
