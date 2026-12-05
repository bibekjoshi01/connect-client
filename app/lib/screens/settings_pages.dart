import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../ui/components.dart';
import '../ui/cidn_format.dart';
import '../calling/call_platform.dart';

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
                  formatCidn(cidn),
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
                      await Clipboard.setData(
                        ClipboardData(text: formatCidn(cidn)),
                      );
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

class PreferencesScreen extends StatefulWidget {
  const PreferencesScreen({super.key, required this.platform});
  final CallPlatform platform;
  @override
  State<PreferencesScreen> createState() => _PreferencesScreenState();
}

class _PreferencesScreenState extends State<PreferencesScreen>
    with WidgetsBindingObserver {
  Map<String, bool> _flags = {};
  bool _busy = false;
  Map<String, int> _delivery = {};
  void _registrationChanged() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.platform.addListener(_registrationChanged);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.platform.removeListener(_registrationChanged);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    final flags = await widget.platform.capabilities();
    final delivery = await widget.platform.deliveryDiagnostics();
    if (mounted) {
      setState(() {
        _flags = flags;
        _delivery = delivery;
      });
    }
  }

  Future<void> _enable() async {
    setState(() => _busy = true);
    final allowed = await widget.platform.enableNotifications();
    await _refresh();
    if (mounted) {
      setState(() => _busy = false);
      if (!allowed) {
        showFeedback(context, 'Enable call notifications in Android settings.');
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Notifications & Sounds')),
    body: SafeArea(
      child: PageContent(
        children: [
          const SupportingText(
            'Android manages incoming call alerts, ringtone, vibration and lock-screen visibility.',
          ),
          const SectionLabel('Incoming calls'),
          SurfaceCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(CupertinoIcons.bell),
                  title: const Text('Call Notifications'),
                  subtitle: Text(
                    _flags['notifications'] == true
                        ? 'Allowed'
                        : 'Allow notifications to hear incoming calls',
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton(
                      key: const ValueKey('enable-call-notifications'),
                      onPressed: _busy || !widget.platform.enabled
                          ? null
                          : _enable,
                      child: const Text('Enable'),
                    ),
                  ),
                ),
                ListTile(
                  title: const Text('Ringtone & Vibration'),
                  subtitle: const Text(
                    'Change Incoming calls in Android notification settings',
                  ),
                  trailing: const Icon(CupertinoIcons.chevron_right),
                  onTap: widget.platform.enabled
                      ? widget.platform.settings
                      : null,
                ),
                ListTile(
                  title: const Text('Lock-Screen Calls'),
                  subtitle: Text(
                    _flags['full_screen'] == true
                        ? 'Full-screen alerts allowed'
                        : 'Allow full-screen alerts in Android settings',
                  ),
                  trailing: const Icon(CupertinoIcons.chevron_right),
                  onTap: widget.platform.enabled
                      ? widget.platform.fullScreenSettings
                      : null,
                ),
              ],
            ),
          ),
          const SectionLabel('Delivery'),
          SupportingText(
            _flags['push'] == true
                ? (widget.platform.registrationState ==
                          PushRegistrationState.ready
                      ? 'This device is registered for incoming calls.'
                      : widget.platform.registrationState ==
                            PushRegistrationState.registering
                      ? 'Preparing incoming calls…'
                      : 'This device is not registered for incoming calls yet. Check your connection and retry.')
                : 'Incoming push is not configured in this build. Add Firebase configuration when building for deployment.',
          ),
          if (widget.platform.enabled)
            TextButton(
              key: const ValueKey('retry-push-registration'),
              onPressed:
                  widget.platform.registrationState ==
                      PushRegistrationState.registering
                  ? null
                  : widget.platform.retryRegistration,
              child: const Text('Retry Incoming Call Setup'),
            ),
          if (_delivery.isNotEmpty)
            ExpansionTile(
              title: const Text('Delivery Diagnostics'),
              children: [
                for (final entry in _delivery.entries)
                  ListTile(
                    title: Text(entry.key.replaceAll('_', ' ')),
                    trailing: Text('${entry.value}'),
                  ),
              ],
            ),
          const SizedBox(height: 20),
          const SupportingText(
            'Force stopping the app prevents incoming notifications until you open it again. Device battery restrictions and Do Not Disturb can silence calls. No calls are placed or answered without your action.',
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
      title: const Text('Help & Feedback'),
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
              'Enter or paste a CIDN on the dialer, then tap the call button. The other person can accept or reject in the app or from an incoming-call notification. Incoming delivery needs notification permission and a build configured for push.',
            ),
            (
              'Are calls connected?',
              'Grant microphone access and wait for Connected. An ongoing call can continue with the screen locked. Incoming notifications require Firebase configuration and Android notification permissions.',
            ),
            (
              'Where is my data saved?',
              'Accounts are saved on the Connect server. Your session is stored securely on this device for up to seven days. Contacts are saved securely for each account on this phone and are not synced to other phones. Dialer input stays in memory. Android manages call notification settings.',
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
            'Accounts and native voice calls are supported. Audio passes through the trusted Connect relay with TLS on each connection.',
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
      title: const Text('Privacy & Device'),
    ),
    body: const SafeArea(
      child: PageContent(
        children: [
          SectionLabel('Your account'),
          SurfaceCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Secure Account Access'),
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
                Text('One Active Session'),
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
