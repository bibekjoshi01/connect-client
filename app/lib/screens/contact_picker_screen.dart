import 'package:flutter/material.dart';

import '../contacts/contacts.dart';
import '../ui/cidn_format.dart';
import '../ui/components.dart';

class ContactPickerScreen extends StatefulWidget {
  const ContactPickerScreen({super.key, required this.contacts});
  final ContactsController contacts;

  @override
  State<ContactPickerScreen> createState() => _ContactPickerScreenState();
}

class _ContactPickerScreenState extends State<ContactPickerScreen> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Choose Contact')),
    body: SafeArea(
      child: ListenableBuilder(
        listenable: widget.contacts,
        builder: (context, _) {
          final contacts = widget.contacts;
          final query = _search.text.trim().toLowerCase();
          final digits = unformatCidn(query);
          final matches = contacts.contacts
              .where(
                (contact) =>
                    contact.name.toLowerCase().contains(query) ||
                    (digits.isNotEmpty && contact.cidn.contains(digits)),
              )
              .toList();
          return CustomScrollView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                sliver: SliverToBoxAdapter(
                  child: TextField(
                    key: const ValueKey('search-picker-contacts'),
                    controller: _search,
                    onChanged: (_) => setState(() {}),
                    textInputAction: TextInputAction.search,
                    decoration: InputDecoration(
                      hintText: 'Search Contacts',
                      prefixIcon: const Icon(Icons.search_rounded),
                      suffixIcon: _search.text.isEmpty
                          ? null
                          : IconButton(
                              tooltip: 'Clear Search',
                              onPressed: () => setState(_search.clear),
                              icon: const Icon(Icons.close_rounded),
                            ),
                    ),
                  ),
                ),
              ),
              if (contacts.loading)
                const SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (contacts.error != null)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(contacts.error!, textAlign: TextAlign.center),
                        const SizedBox(height: 12),
                        TextButton(
                          onPressed: contacts.load,
                          child: const Text('Retry'),
                        ),
                      ],
                    ),
                  ),
                )
              else if (matches.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: Text(
                      contacts.contacts.isEmpty
                          ? 'No Contacts Yet'
                          : 'No Matching Contacts',
                    ),
                  ),
                )
              else
                SliverList.builder(
                  itemCount: matches.length,
                  itemBuilder: (context, index) {
                    final contact = matches[index];
                    return ListTile(
                      key: ValueKey('pick-contact-${contact.cidn}'),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 24,
                        vertical: 4,
                      ),
                      leading: PersonAvatar(
                        contact.name,
                        radius: 22,
                        tint: avatarTint(contact.cidn),
                      ),
                      title: Text(
                        contact.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(formatCidn(contact.cidn)),
                      onTap: () => Navigator.of(context).pop(contact.cidn),
                    );
                  },
                ),
            ],
          );
        },
      ),
    ),
  );
}
