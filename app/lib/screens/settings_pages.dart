import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../ui/components.dart';

class MyCallIdScreen extends StatelessWidget {
  const MyCallIdScreen({super.key, required this.username, required this.cidn});
  final String username;
  final String cidn;
  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Theme.of(context).colorScheme.surfaceContainerLowest,
    appBar: AppBar(
      backgroundColor: Theme.of(context).colorScheme.surfaceContainerLowest,
      title: const Text('My CIDN'),
    ),
    body: SafeArea(
      child: PageContent(
        children: [
          const SizedBox(height: 24),
          Center(child: PersonAvatar(username, radius: 44)),
          const SizedBox(height: 20),
          Text(
            '@$username',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.headlineMedium,
          ),
          const SizedBox(height: 8),
          Text(
            'Your permanent Connect identification number',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SectionLabel('CIDN'),
          SurfaceCard(
            child: Column(
              children: [
                SelectableText(
                  cidn,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 24,
                    height: 1.6,
                    letterSpacing: .2,
                  ),
                ),
                const SizedBox(height: 20),
                FilledButton.icon(
                  onPressed: () async {
                    try {
                      await Clipboard.setData(ClipboardData(text: cidn));
                      if (context.mounted) {
                        showFeedback(context, 'CIDN copied');
                      }
                    } on PlatformException {
                      if (context.mounted) {
                        showFeedback(
                          context,
                          'Could not copy. Select the ID to copy it.',
                        );
                      }
                    }
                  },
                  icon: const Icon(CupertinoIcons.doc_on_doc, size: 20),
                  label: const Text('Copy CIDN'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          const SupportingText(
            'Use this CIDN to log in. Your username can change; your CIDN stays permanent. A CIDN is not a password.',
          ),
        ],
      ),
    ),
  );
}

class PreferencesScreen extends StatelessWidget {
  const PreferencesScreen({
    super.key,
    required this.notifications,
    required this.sounds,
    required this.onNotifications,
    required this.onSounds,
  });
  final bool notifications;
  final bool sounds;
  final ValueChanged<bool> onNotifications;
  final ValueChanged<bool> onSounds;
  @override
  Widget build(BuildContext context) => _PreferencesBody(
    notifications: notifications,
    sounds: sounds,
    onNotifications: onNotifications,
    onSounds: onSounds,
  );
}

class _PreferencesBody extends StatefulWidget {
  const _PreferencesBody({
    required this.notifications,
    required this.sounds,
    required this.onNotifications,
    required this.onSounds,
  });
  final bool notifications;
  final bool sounds;
  final ValueChanged<bool> onNotifications;
  final ValueChanged<bool> onSounds;
  @override
  State<_PreferencesBody> createState() => _PreferencesBodyState();
}

class _PreferencesBodyState extends State<_PreferencesBody> {
  late bool _notifications = widget.notifications;
  late bool _sounds = widget.sounds;
  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Theme.of(context).colorScheme.surfaceContainerLowest,
    appBar: AppBar(
      backgroundColor: Theme.of(context).colorScheme.surfaceContainerLowest,
      title: const Text('Notifications & sounds'),
    ),
    body: SafeArea(
      child: PageContent(
        children: [
          const SupportingText('Choose how Connect should get your attention.'),
          const SectionLabel('Preferences'),
          SurfaceCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                SwitchListTile.adaptive(
                  title: const Text('Call notifications'),
                  subtitle: const Text('Show incoming and missed calls'),
                  value: _notifications,
                  onChanged: (value) {
                    setState(() => _notifications = value);
                    widget.onNotifications(value);
                  },
                ),
                const Divider(indent: 16, height: .5),
                SwitchListTile.adaptive(
                  title: const Text('Keypad sounds'),
                  subtitle: const Text('Play a tone when entering a CIDN'),
                  value: _sounds,
                  onChanged: (value) {
                    setState(() => _sounds = value);
                    widget.onSounds(value);
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          const SupportingText(
            'Preview preferences only. No sounds, notifications or Android permissions are used. Delivery will depend on Android settings and platform restrictions.',
          ),
        ],
      ),
    ),
  );
}

class HelpScreen extends StatelessWidget {
  const HelpScreen({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Theme.of(context).colorScheme.surfaceContainerLowest,
    appBar: AppBar(
      backgroundColor: Theme.of(context).colorScheme.surfaceContainerLowest,
      title: const Text('Help & feedback'),
    ),
    body: SafeArea(
      child: PageContent(
        children: [
          Text(
            'How can we help?',
            style: Theme.of(context).textTheme.headlineMedium,
          ),
          const SizedBox(height: 16),
          for (final item in const [
            (
              'What is a CIDN?',
              'A CIDN is a permanent 10-digit Connect identification number. Log in using your CIDN and password; usernames are for display. Keep leading zeros.',
            ),
            (
              'How do I make a call?',
              'Enter or paste a CIDN on the dialer, then tap the call button. Both apps must be open and connected. The other person can accept or reject your call.',
            ),
            (
              'Are calls connected?',
              'Voice calls work while both apps are open. Grant microphone access and wait for Connected. Background incoming calls are not available yet.',
            ),
            (
              'Where is my data saved?',
              'Accounts are saved on the Connect server. Your session is stored securely on this device for up to seven days. Dialer input and preview preferences stay in memory.',
            ),
            (
              'Can I move to another device?',
              'Log in with your CIDN and password on another device; the previous session is revoked. A recovery code can recover a forgotten CIDN or reset your password.',
            ),
          ])
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: Text(item.$1),
              children: [
                Padding(
                  padding: const EdgeInsets.only(bottom: 20),
                  child: SupportingText(item.$2),
                ),
              ],
            ),
          const SectionLabel('Feedback'),
          const SupportingText(
            'Use this design review to flag confusing screens, missing actions or layout issues. Nothing is sent from this app.',
          ),
          const SectionLabel('About Connect'),
          const Text('Version 0.1.0'),
          const SizedBox(height: 8),
          const SupportingText(
            'Accounts and foreground voice calls are supported. Audio passes through the trusted Connect relay with TLS on each connection.',
          ),
        ],
      ),
    ),
  );
}

class PrivacyScreen extends StatelessWidget {
  const PrivacyScreen({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Theme.of(context).colorScheme.surfaceContainerLowest,
    appBar: AppBar(
      backgroundColor: Theme.of(context).colorScheme.surfaceContainerLowest,
      title: const Text('Privacy & device'),
    ),
    body: const SafeArea(
      child: PageContent(
        children: [
          SectionLabel('Your account'),
          SurfaceCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Secure account access'),
                SizedBox(height: 12),
                SupportingText(
                  'Account requests use verified HTTPS. The session token is stored using Android secure storage and excluded from backups. Passwords and recovery codes are not saved by the app. No audio is recorded.',
                ),
              ],
            ),
          ),
          SectionLabel('Device access'),
          SurfaceCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('One active session'),
                SizedBox(height: 12),
                SupportingText(
                  'Logging in on another device revokes this session. Sessions expire after seven days and are checked when the app resumes and while it is active. There is no automatic refresh. Two-factor authentication is not enabled yet.',
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
