import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../app/connect_scope.dart';
import '../models/call_drivers.dart';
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
                // Dark modules on white in both themes so any scanner reads it.
                Container(
                  key: const ValueKey('cidn-qr'),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: QrImageView(
                    data: cidn,
                    size: 184,
                    backgroundColor: Colors.white,
                    semanticsLabel: 'QR code for CIDN $cidn',
                  ),
                ),
                const SizedBox(height: 16),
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
            'People can scan this code or enter your CIDN to add you. Use this CIDN to log in. Your username can change; your CIDN stays permanent. A CIDN is not a password.',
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
              'Enter or paste a CIDN on the keypad, or tap someone in Recents, Contacts or your Home favorites. With demo calls on, the call is simulated: it rings and connects without contacting anyone.',
            ),
            (
              'Are calls connected?',
              'Not yet. Calls are simulated in demo mode, and with demo calls off they end as not connected. Only account actions communicate with the server.',
            ),
            (
              'Where is my data saved?',
              'Accounts are saved on the Connect server. Your session is stored securely on this device for up to seven days. Contacts, call history, keypad input and preferences stay in memory on this device and are cleared when you log out or restart the app.',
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
          const Text('Version 0.1.0 · Design preview'),
          const SizedBox(height: 8),
          const SupportingText(
            'Account services are connected. Calling and media are not connected.',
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
          SectionLabel('Contacts and calls'),
          SurfaceCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Kept on this device'),
                SizedBox(height: 12),
                SupportingText(
                  'Contacts and call history are not uploaded. They stay in memory and are cleared when you log out or restart the app. Blocking hides a contact’s calls on this device only.',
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

/// Demo calling controls. Real calling is not connected yet.
class CallingScreen extends StatelessWidget {
  const CallingScreen({super.key});

  Future<void> _reset(BuildContext context) async {
    final reset = await confirmAction(
      context,
      title: 'Reset demo data?',
      message: 'Sample contacts and call history are restored on this device. Your account is not affected.',
      action: 'Reset',
    );
    if (!reset || !context.mounted) return;
    final session = ConnectScope.sessionOf(context);
    if (session.inCall) session.end();
    ConnectScope.storeOf(context).resetDemoData(DateTime.now());
    session.replaceDriver(driverForDemoMode(true));
    showFeedback(context, 'Demo data restored');
  }

  @override
  Widget build(BuildContext context) {
    final store = ConnectScope.storeOf(context);
    final session = ConnectScope.sessionOf(context);
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: colors.surfaceContainerLowest,
      appBar: AppBar(
        backgroundColor: colors.surfaceContainerLowest,
        title: const Text('Calling'),
      ),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: Listenable.merge([store, session]),
          builder: (context, _) {
            final driver = session.driver;
            return PageContent(
              children: [
                const SupportingText(
                  'Connect can’t place real calls yet. Demo calls let you try the call screen, Recents and Contacts with sample people.',
                ),
                const SectionLabel('Demo'),
                SurfaceCard(
                  padding: EdgeInsets.zero,
                  child: Column(
                    children: [
                      SwitchListTile.adaptive(
                        key: const ValueKey('demo-mode'),
                        title: const Text('Demo calls'),
                        subtitle: const Text(
                          'Calls ring and connect on a timer. Turn off to see how calls behave without a connection.',
                        ),
                        value: store.demoMode,
                        onChanged: (value) {
                          store.setDemoMode(value);
                          session.replaceDriver(driverForDemoMode(value));
                        },
                      ),
                      const Divider(indent: 16, height: .5),
                      ListTile(
                        key: const ValueKey('simulate-incoming'),
                        enabled: driver is DemoCallDriver && !session.inCall,
                        title: const Text('Simulate incoming call'),
                        subtitle: const Text('From a sample contact'),
                        onTap: () => (driver as DemoCallDriver).simulate(
                          DemoScenario.incomingCall,
                        ),
                      ),
                      const Divider(indent: 16, height: .5),
                      ListTile(
                        key: const ValueKey('reset-demo'),
                        title: Text(
                          'Reset demo data',
                          style: TextStyle(color: colors.error),
                        ),
                        onTap: () => _reset(context),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 24),
                const SupportingText(
                  'Sample contacts use fictional CIDNs, not real accounts. Contacts and call history stay in memory on this device and are cleared when you log out or restart the app.',
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
