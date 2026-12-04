import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app/connect_scope.dart';
import '../models/cidn.dart';
import '../models/connect_store.dart';
import '../models/contact.dart';
import '../ui/components.dart';

/// Adds a contact, or renames [contact] when given. A saved contact's CIDN
/// cannot change; delete and re-add instead.
Future<void> openContactForm(
  BuildContext context, {
  Contact? contact,
  String? initialCidn,
}) => Navigator.of(context).push<void>(
  MaterialPageRoute(
    builder: (_) =>
        ContactFormScreen(contact: contact, initialCidn: initialCidn),
  ),
);

class ContactFormScreen extends StatefulWidget {
  const ContactFormScreen({super.key, this.contact, this.initialCidn});
  final Contact? contact;
  final String? initialCidn;
  @override
  State<ContactFormScreen> createState() => _ContactFormScreenState();
}

class _ContactFormScreenState extends State<ContactFormScreen> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.contact?.name);
  late final _cidn = TextEditingController(
    text: widget.contact?.cidn ?? widget.initialCidn,
  );
  String? _duplicate;

  bool get _editing => widget.contact != null;

  @override
  void dispose() {
    _name.dispose();
    _cidn.dispose();
    super.dispose();
  }

  void _save() {
    setState(() => _duplicate = null);
    if (!_form.currentState!.validate()) return;
    final store = ConnectScope.storeOf(context);
    if (_editing) {
      store.renameContact(widget.contact!, _name.text);
      Navigator.pop(context);
      return;
    }
    final result = store.addContact(
      name: _name.text,
      cidn: normalizeCidn(_cidn.text)!,
    );
    if (result == AddContactResult.duplicate) {
      setState(() => _duplicate = 'This CIDN is already in your contacts.');
      return;
    }
    Navigator.pop(context);
    showFeedback(context, 'Contact saved');
  }

  @override
  Widget build(BuildContext context) {
    final title = _editing ? 'Edit contact' : 'New contact';
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: SafeArea(
        child: PageContent(
          children: [
            Form(
              key: _form,
              child: Column(
                children: [
                  TextFormField(
                    key: const ValueKey('contact-name-field'),
                    controller: _name,
                    autofocus: !_editing && widget.initialCidn != null,
                    maxLength: 48,
                    textCapitalization: TextCapitalization.words,
                    textInputAction: TextInputAction.next,
                    decoration: textFieldDecoration(
                      context,
                      label: 'Name',
                      hint: 'How this person appears to you',
                    ),
                    validator: (value) =>
                        (value ?? '').trim().isEmpty ? 'Enter a name.' : null,
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    key: const ValueKey('contact-cidn-field'),
                    controller: _cidn,
                    enabled: !_editing,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    maxLength: 10,
                    decoration: textFieldDecoration(
                      context,
                      label: 'CIDN',
                      hint: 'Their 10-digit CIDN',
                      helper: _editing
                          ? 'A saved contact’s CIDN can’t be changed.'
                          : null,
                    ).copyWith(errorText: _duplicate),
                    onFieldSubmitted: (_) => _save(),
                    validator: (value) =>
                        _editing || normalizeCidn(value ?? '') != null ? null : 'Enter a 10-digit CIDN. Repeated-digit numbers are not valid.',
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),
            FilledButton(
              key: const ValueKey('save-contact'),
              onPressed: _save,
              child: const Text('Save'),
            ),
            const SizedBox(height: 16),
            const SupportingText(
              'Saved on this device only. Connect doesn’t check whether a CIDN belongs to an account yet.',
            ),
          ],
        ),
      ),
    );
  }
}
