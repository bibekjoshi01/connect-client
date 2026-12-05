import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../auth/auth_models.dart';
import '../contacts/contacts.dart';
import '../ui/components.dart';
import '../ui/cidn_format.dart';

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
    required this.onCall,
  });
  final ContactsController contacts;
  final ValueChanged<String> onCall;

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
      final query = _search.text.trim().toLowerCase();
      final matches = contacts.contacts
          .where(
            (c) =>
                c.name.toLowerCase().contains(query) ||
                (unformatCidn(query).isNotEmpty &&
                    c.cidn.contains(unformatCidn(query))),
          )
          .toList();
      final canEdit =
          !contacts.loading && !contacts.busy && contacts.error == null;
      return SafeArea(
        child: Column(
          children: [
            if (contacts.error != null)
              MaterialBanner(
                content: Text(contacts.error!),
                actions: [
                  TextButton(
                    onPressed: contacts.load,
                    child: const Text('Retry'),
                  ),
                ],
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
              child: TextField(
                key: const ValueKey('search-contacts'),
                controller: _search,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  hintText: 'Search by name or CIDN',
                  prefixIcon: const Icon(CupertinoIcons.search),
                  suffixIcon: query.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Clear Search',
                          onPressed: () => setState(_search.clear),
                          icon: const Icon(CupertinoIcons.clear_circled_solid),
                        ),
                ),
              ),
            ),
            Expanded(
              child: contacts.loading
                  ? const Center(child: CircularProgressIndicator())
                  : contacts.error != null && contacts.contacts.isEmpty
                  ? const SizedBox.shrink()
                  : contacts.contacts.isEmpty
                  ? Center(
                      child: PageContent(
                        children: [
                          const SizedBox(height: 36),
                          Icon(
                            CupertinoIcons.person_2,
                            size: 56,
                            color: Theme.of(context)
                                .colorScheme
                                .onSurfaceVariant,
                          ),
                          const SizedBox(height: 20),
                          Text(
                            'No Contacts Yet',
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                          const SizedBox(height: 8),
                          const SupportingText(
                            'Save a name and CIDN to call someone easily.',
                            center: true,
                          ),
                          const SizedBox(height: 24),
                          FilledButton.icon(
                            onPressed: canEdit
                                ? () => editContact(context, contacts)
                                : null,
                            icon: const Icon(CupertinoIcons.plus),
                            label: const Text('Add Contact'),
                          ),
                        ],
                      ),
                    )
                  : matches.isEmpty
                  ? const Center(child: Text('No Matching Contacts'))
                  : ListView.separated(
                      key: const ValueKey('contacts-list'),
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
                      itemCount: matches.length,
                      separatorBuilder: (_, _) =>
                          const Divider(indent: 76, height: 1),
                      itemBuilder: (context, index) {
                        final contact = matches[index];
                        return ListTile(
                          key: ValueKey('contact-${contact.cidn}'),
                          leading: PersonAvatar(
                            contact.name,
                            radius: 24,
                            tint: index,
                          ),
                          title: Text(contact.name),
                          subtitle: Text(formatCidn(contact.cidn)),
                          onTap: canEdit
                              ? () => editContact(
                                  context,
                                  contacts,
                                  contact: contact,
                                )
                              : null,
                          trailing: IconButton(
                            key: ValueKey('call-contact-${contact.cidn}'),
                            tooltip: 'Call ${contact.name}',
                            icon: const Icon(CupertinoIcons.phone_fill),
                            color: Theme.of(context).colorScheme.primary,
                            onPressed: () => widget.onCall(contact.cidn),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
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
              onPressed: _busy ? null : _delete,
              icon: const Icon(CupertinoIcons.trash),
            ),
        ],
      ),
      body: SafeArea(
        child: PageContent(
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
                  const SizedBox(height: 20),
                  const SupportingText(
                    'This name is saved only in your contacts. The person’s account username is managed by them.',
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
