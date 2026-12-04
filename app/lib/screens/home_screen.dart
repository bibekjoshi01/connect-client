import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../app/connect_scope.dart';
import '../ui/components.dart';
import 'call_preview_screen.dart';
import 'contacts_screen.dart';
import 'settings_pages.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({
    super.key,
    required this.username,
    required this.cidn,
    this.onBrowseContacts,
  });
  final String username;
  final String cidn;
  final VoidCallback? onBrowseContacts;

  @override
  Widget build(BuildContext context) {
    final store = ConnectScope.storeOf(context);
    return PageContent(
      key: const ValueKey('account-home'),
      children: [
        const PageHeading('Home'),
        SurfaceCard(
          child: Column(
            children: [
              PersonAvatar(username, radius: 40),
              const SizedBox(height: 16),
              Text('@$username', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 24),
              const SectionLabel('Your CIDN'),
              SelectableText(
                cidn,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.headlineMedium,
              ),
              const SizedBox(height: 12),
              TextButton(
                key: const ValueKey('share-cidn'),
                onPressed: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) =>
                        MyCallIdScreen(username: username, cidn: cidn),
                  ),
                ),
                child: const Text('Show QR code', textAlign: TextAlign.center),
              ),
            ],
          ),
        ),
        const SectionLabel('Favorites'),
        ListenableBuilder(
          listenable: store,
          builder: (context, _) {
            final favorites = store.favorites;
            if (favorites.isEmpty) {
              return SurfaceCard(
                child: Column(
                  children: [
                    const SupportingText(
                      'Star a contact to call them from here.',
                      center: true,
                    ),
                    if (onBrowseContacts != null) ...[
                      const SizedBox(height: 8),
                      TextButton(
                        key: const ValueKey('browse-contacts'),
                        onPressed: onBrowseContacts,
                        child: const Text('Browse contacts'),
                      ),
                    ],
                  ],
                ),
              );
            }
            return SurfaceCard(
              key: const ValueKey('favorites'),
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  for (final (index, contact) in favorites.indexed) ...[
                    if (index > 0) const Divider(indent: 70, height: .5),
                    ContactRow(
                      contact: contact,
                      onTap: () => placeCall(context, contact.cidn),
                      trailing: IconButton(
                        key: ValueKey('favorite-info-${contact.cidn}'),
                        tooltip: 'Contact details',
                        icon: Icon(
                          CupertinoIcons.info,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                        onPressed: () => openContact(context, contact),
                      ),
                    ),
                  ],
                ],
              ),
            );
          },
        ),
      ],
    );
  }
}
