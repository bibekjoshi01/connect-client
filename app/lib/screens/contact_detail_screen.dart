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
      final history = widget.recents.forCidn(contact.cidn).take(5).toList();
      final username = history
          .map((r) => r.username)
          .firstWhere((u) => u.isNotEmpty, orElse: () => '');
      return Scaffold(
        appBar: AppBar(
          leading: IconButton(
            tooltip: 'Back',
            icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 22),
            onPressed: () => Navigator.maybePop(context),
          ),
          actions: [
            PopupMenuButton<String>(
              key: const ValueKey('contact-menu'),
              tooltip: 'More options',
              icon: const Icon(Icons.more_vert_rounded),
              enabled: _ready,
              onSelected: (value) => value == 'edit'
                  ? editContact(context, widget.contacts, contact: contact)
                  : _delete(),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'edit', child: Text('Edit contact')),
                PopupMenuItem(value: 'delete', child: Text('Delete contact')),
              ],
            ),
            const SizedBox(width: 6),
          ],
        ),
        body: SafeArea(
          top: false,
          child: PageContent(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
            children: [
              Center(
                child: PersonAvatar(
                  contact.name,
                  radius: 54,
                  tint: avatarTint(contact.cidn),
                ),
              ),
              const SizedBox(height: 18),
              Text(
                contact.name,
                key: const ValueKey('contact-detail-name'),
                textAlign: TextAlign.center,
                style: theme.textTheme.headlineMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (username.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  '@$username',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
              const SizedBox(height: 22),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  _Action(
                    key: const ValueKey('call-contact-detail'),
                    icon: Icons.call_outlined,
                    label: 'Call',
                    onTap: _call,
                  ),
                  const SizedBox(width: 8),
                  _Action(
                    key: const ValueKey('edit-contact'),
                    icon: Icons.edit_outlined,
                    label: 'Edit',
                    onTap: _ready
                        ? () => editContact(
                            context,
                            widget.contacts,
                            contact: contact,
                          )
                        : null,
                  ),
                ],
              ),
              const SizedBox(height: 12),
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
                  onTap: _call,
                  trailing: IconButton(
                    tooltip: 'Copy CIDN',
                    color: colors.primary,
                    onPressed: _copy,
                    icon: const Icon(Icons.copy_rounded, size: 22),
                  ),
                ),
              ),
              if (history.isNotEmpty) ...[
                const SizedBox(height: 12),
                SurfaceCard(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Recent calls',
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
              const SizedBox(height: 12),
              GroupCard(
                indent: 58,
                children: [
                  ListTile(
                    minTileHeight: 52,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                    leading: Icon(
                      Icons.copy_rounded,
                      color: colors.onSurfaceVariant,
                    ),
                    title: const Text('Copy CIDN'),
                    onTap: _copy,
                  ),
                  ListTile(
                    key: const ValueKey('delete-contact'),
                    minTileHeight: 52,
                    enabled: _ready,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                    iconColor: colors.error,
                    textColor: colors.error,
                    leading: const Icon(Icons.delete_outline_rounded),
                    title: const Text('Delete contact'),
                    onTap: _delete,
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    },
  );
}

class _Action extends StatelessWidget {
  const _Action({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return SizedBox(
      width: 89,
      child: Column(
        children: [
          IconButton.filled(
            tooltip: label,
            onPressed: onTap,
            style: IconButton.styleFrom(
              backgroundColor: colors.primaryContainer,
              foregroundColor: colors.primary,
              fixedSize: const Size(56, 56),
            ),
            icon: Icon(icon, size: 22),
          ),
          const SizedBox(height: 8),
          Text(
            label,
            style: Theme.of(context).textTheme.labelMedium
                ?.copyWith(fontWeight: FontWeight.w500),
          ),
        ],
      ),
    );
  }
}
