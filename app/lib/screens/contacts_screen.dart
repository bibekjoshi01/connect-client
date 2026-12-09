import 'package:flutter/material.dart';

import '../auth/auth_models.dart';
import '../contacts/contacts.dart';
import '../recents/recents.dart';
import '../ui/components.dart';
import '../ui/cidn_format.dart';
import 'contact_detail_screen.dart';

Future<void> editContact(
  BuildContext context,
  ContactsController contacts, {
  Contact? contact,
  String? cidn,
}) => Navigator.of(context).push<void>(
  MaterialPageRoute(
    builder: (_) =>
        ContactEditor(contacts: contacts, contact: contact, cidn: cidn),
  ),
);

class ContactsScreen extends StatefulWidget {
  const ContactsScreen({
    super.key,
    required this.contacts,
    required this.recents,
    required this.username,
    required this.onCall,
    this.onAvatar,
  });
  final ContactsController contacts;
  final RecentsController recents;
  final String username;
  final ValueChanged<String> onCall;
  final VoidCallback? onAvatar;

  @override
  State<ContactsScreen> createState() => _ContactsScreenState();
}

class _ContactsScreenState extends State<ContactsScreen> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.contacts,
    builder: (context, _) {
      final contacts = widget.contacts;
      final theme = Theme.of(context);
      final colors = theme.colorScheme;
      final query = _search.text.trim().toLowerCase();
      final digits = unformatCidn(query);
      final matches = contacts.contacts
          .where(
            (c) =>
                c.name.toLowerCase().contains(query) ||
                (digits.isNotEmpty && c.cidn.contains(digits)),
          )
          .toList();
      final sections = <String, List<Contact>>{};
      for (final contact in matches) {
        final first = contact.name.characters.first.toUpperCase();
        final letter = RegExp(r'[A-Z]').hasMatch(first) ? first : '#';
        sections.putIfAbsent(letter, () => []).add(contact);
      }
      final canEdit =
          !contacts.loading && !contacts.busy && contacts.error == null;
      return CustomScrollView(
        key: const ValueKey('contacts-list'),
        slivers: [
          if (contacts.error != null)
            SliverToBoxAdapter(
              child: MaterialBanner(
                content: Text(contacts.error!),
                actions: [
                  TextButton(
                    onPressed: contacts.load,
                    child: const Text('Retry'),
                  ),
                ],
              ),
            ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AppSearchBar(
                    fieldKey: const ValueKey('search-contacts'),
                    controller: _search,
                    hint: 'Search contacts',
                    avatarName: widget.username,
                    onAvatar: widget.onAvatar,
                    onChanged: (_) => setState(() {}),
                  ),
                ],
              ),
            ),
          ),
          if (contacts.loading)
            const SliverFillRemaining(
              hasScrollBody: false,
              child: Center(child: CircularProgressIndicator()),
            )
          else if (contacts.error != null && contacts.contacts.isEmpty)
            const SliverToBoxAdapter(child: SizedBox.shrink())
          else if (contacts.contacts.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 24, 24, 96),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Icon(
                      Icons.people_outline_rounded,
                      size: 48,
                      color: colors.onSurfaceVariant,
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'No Contacts Yet',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.titleLarge,
                    ),
                    const SizedBox(height: 8),
                    const SupportingText(
                      'Save a name and CIDN to call someone easily.',
                      center: true,
                    ),
                    const SizedBox(height: 20),
                    Center(
                      child: FilledButton.tonalIcon(
                        onPressed: canEdit
                            ? () => editContact(context, contacts)
                            : null,
                        icon: const Icon(Icons.add_rounded),
                        label: const Text('Add Contact'),
                      ),
                    ),
                  ],
                ),
              ),
            )
          else if (matches.isEmpty)
            const SliverFillRemaining(
              hasScrollBody: false,
              child: Center(child: Text('No Matching Contacts')),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 96),
              sliver: SliverList.builder(
                itemCount: sections.length,
                itemBuilder: (context, index) {
                  final entry = sections.entries.elementAt(index);
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SectionLabel(entry.key),
                      GroupCard(
                        indent: 74,
                        children: [
                          for (final contact in entry.value)
                            ListTile(
                              key: ValueKey('contact-${contact.cidn}'),
                              minTileHeight: 56,
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 20,
                              ),
                              leading: PersonAvatar(
                                contact.name,
                                radius: 20,
                                tint: avatarTint(contact.cidn),
                              ),
                              horizontalTitleGap: 14,
                              title: Text(
                                contact.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodyLarge,
                              ),
                              onTap: () => openContact(
                                context,
                                contact: contact,
                                contacts: contacts,
                                recents: widget.recents,
                                onCall: widget.onCall,
                              ),
                            ),
                        ],
                      ),
                    ],
                  );
                },
              ),
            ),
        ],
      );
    },
  );
}

class ContactEditor extends StatefulWidget {
  const ContactEditor({
    super.key,
    required this.contacts,
    this.contact,
    this.cidn,
  });
  final ContactsController contacts;
  final Contact? contact;
  final String? cidn;

  @override
  State<ContactEditor> createState() => _ContactEditorState();
}

class _ContactEditorState extends State<ContactEditor> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.contact?.name);
  late final _cidn = TextEditingController(
    text: formatCidn(widget.contact?.cidn ?? widget.cidn ?? ''),
  );
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _cidn.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy || !_form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.contacts.save(
        Contact(cidn: unformatCidn(_cidn.text), name: _name.text),
        replacing: widget.contact?.cidn,
      );
      if (mounted) Navigator.pop(context);
    } on ContactsFailure catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete() async {
    if (_busy) return;
    final confirmed = await confirmAction(
      context,
      title: 'Delete Contact?',
      message: 'Remove this saved contact from this account on your phone?',
      action: 'Delete Contact',
    );
    if (!mounted || confirmed != true) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.contacts.remove(widget.contact!.cidn);
      if (mounted) Navigator.pop(context);
    } on ContactsFailure catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: Scaffold(
      appBar: AppBar(
        title: Text(widget.contact == null ? 'Add Contact' : 'Edit Contact'),
        actions: [
          if (widget.contact != null)
            IconButton(
              key: const ValueKey('delete-contact'),
              tooltip: 'Delete Contact',
              color: Theme.of(context).colorScheme.error,
              disabledColor: Theme.of(context).colorScheme.error
                  .withValues(alpha: .38),
              onPressed: _busy ? null : _delete,
              icon: const Icon(Icons.delete_outline_rounded),
            ),
        ],
      ),
      body: SafeArea(
        child: PageContent(
          padding: const EdgeInsets.fromLTRB(16, 32, 16, 32),
          children: [
            Form(
              key: _form,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextFormField(
                    key: const ValueKey('contact-name-field'),
                    controller: _name,
                    enabled: !_busy,
                    textCapitalization: TextCapitalization.words,
                    textInputAction: TextInputAction.next,
                    maxLength: 64,
                    decoration: textFieldDecoration(
                      context,
                      label: 'Name',
                      hint: 'Contact name',
                    ),
                    validator: (value) => contactNameError(value ?? ''),
                  ),
                  const SizedBox(height: 20),
                  TextFormField(
                    key: const ValueKey('contact-cidn-field'),
                    controller: _cidn,
                    enabled: !_busy,
                    keyboardType: TextInputType.number,
                    textInputAction: TextInputAction.done,
                    inputFormatters: [const CidnInputFormatter()],
                    decoration: textFieldDecoration(
                      context,
                      label: 'CIDN',
                      hint: '10-digit CIDN',
                    ),
                    validator: (value) => cidnError(unformatCidn(value ?? '')),
                    onFieldSubmitted: (_) => _save(),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 16),
                    Text(
                      _error!,
                      key: const ValueKey('contact-error'),
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ],
                  const SizedBox(height: 28),
                  FilledButton(
                    key: const ValueKey('save-contact'),
                    onPressed: _busy ? null : _save,
                    child: Text(_busy ? 'Saving…' : 'Save Contact'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
