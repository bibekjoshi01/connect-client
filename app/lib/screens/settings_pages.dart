import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../ui/components.dart';
import '../ui/cidn_format.dart';
import '../calling/call_platform.dart';
import '../auth/auth_controller.dart';

class MyCallIdScreen extends StatelessWidget {
  const MyCallIdScreen({super.key, required this.username, required this.cidn});
  final String username;
  final String cidn;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('My CIDN')),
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
                  icon: const Icon(Icons.copy_rounded, size: 20),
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
  Map<String, bool> _sounds = {};
  bool _busy = false;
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
    final sounds = await widget.platform.soundSettings();
    if (mounted) {
      setState(() {
        _flags = flags;
        _sounds = sounds;
      });
    }
  }

  Future<void> _setSound(String name, bool value) async {
    if (_busy) return;
    setState(() => _busy = true);
    final saved = await widget.platform.setSoundSetting(name, value);
    await _refresh();
    if (!mounted) return;
    setState(() => _busy = false);
    if (!saved) {
      showFeedback(context, 'Could not save sound preferences. Try again.');
    }
  }

  Future<void> _saveRingtone() async {
    if (_busy) return;
    setState(() => _busy = true);
    final saved = await widget.platform.exportRingtone();
    if (!mounted) return;
    setState(() => _busy = false);
    if (saved == true) {
      showFeedback(
        context,
        'Saved. Choose Connect.wav in Ringtone & Vibration.',
      );
    } else if (saved == false) {
      showFeedback(context, 'Could not save the ringtone. Please try again.');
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
          const SectionLabel('Notifications'),
          GroupCard(
            children: [
              ListTile(
                key: const ValueKey('enable-call-notifications'),
                leading: const Icon(Icons.notifications_none_rounded),
                title: const Text('Call Notifications'),
                subtitle: Text(_flags['notifications'] == true ? 'On' : 'Off'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: !_busy && widget.platform.enabled
                    ? (_flags['notifications'] == true
                          ? widget.platform.settings
                          : _enable)
                    : null,
              ),
              ListTile(
                leading: const Icon(Icons.lock_outline_rounded),
                title: const Text('Lock Screen'),
                subtitle: Text(_flags['full_screen'] == true ? 'On' : 'Off'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: widget.platform.enabled
                    ? widget.platform.fullScreenSettings
                    : null,
              ),
            ],
          ),
          const SectionLabel('Sounds'),
          GroupCard(
            children: [
              SwitchListTile(
                key: const ValueKey('keypad-tones'),
                secondary: const Icon(Icons.dialpad_rounded),
                title: const Text('Keypad Tones'),
                subtitle: const Text(
                  'Also follows your phone’s dial-pad sound setting.',
                ),
                value: _sounds['keypad_tones'] ?? true,
                onChanged: widget.platform.enabled && !_busy
                    ? (value) => _setSound('keypad_tones', value)
                    : null,
              ),
              SwitchListTile(
                key: const ValueKey('call-sounds'),
                secondary: const Icon(Icons.graphic_eq_rounded),
                title: const Text('Call Sounds'),
                subtitle: const Text(
                  'Calling, connection and call-ended tones.',
                ),
                value: _sounds['call_sounds'] ?? true,
                onChanged: widget.platform.enabled && !_busy
                    ? (value) => _setSound('call_sounds', value)
                    : null,
              ),
              ListTile(
                leading: const Icon(Icons.volume_up_outlined),
                title: const Text('Ringtone & Vibration'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: widget.platform.enabled
                    ? widget.platform.ringtoneSettings
                    : null,
              ),
              ListTile(
                key: const ValueKey('save-connect-ringtone'),
                leading: const Icon(Icons.download_rounded),
                title: const Text('Save Connect Ringtone'),
                subtitle: const Text(
                  'Save the original tone, then choose it in Ringtone & Vibration.',
                ),
                onTap: widget.platform.enabled && !_busy ? _saveRingtone : null,
              ),
            ],
          ),
          if (widget.platform.enabled &&
              widget.platform.registrationState == PushRegistrationState.failed)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: ListTile(
                leading: const Icon(Icons.info_outline_rounded),
                title: const Text('Incoming Calls Unavailable'),
                trailing: TextButton(
                  key: const ValueKey('retry-push-registration'),
                  onPressed: widget.platform.retryRegistration,
                  child: const Text('Retry'),
                ),
              ),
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
    appBar: AppBar(title: const Text('Help & Feedback'), centerTitle: true),
    body: SafeArea(
      child: PageContent(
        children: [
          for (final item in const [
            (
              'What is a CIDN?',
              'Your CIDN is your permanent 10-digit Connect number. Use it to sign in and share it so people can call you. Your username can change; your CIDN stays the same.',
            ),
            (
              'How do I make a call?',
              'Enter or paste a CIDN on the keypad, then tap the call button. The other person can answer in Connect or from their incoming call notification.',
            ),
            (
              'How do I receive calls?',
              'Allow microphone access and call notifications when asked. Check Notifications & Sounds in Settings if incoming calls do not ring. You can keep talking with your screen locked.',
            ),
            (
              'Where is my data saved?',
              'Your account is saved with Connect. Contacts and call history stay securely on this phone and are not synced to other devices. Connect does not record your calls.',
            ),
            (
              'Can I move to another device?',
              'Sign in with your CIDN and password on your new phone. You will be signed out on your previous phone. If you forget your CIDN or password, use one of your saved recovery codes.',
            ),
          ])
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              leading: const SizedBox(width: 24),
              title: Text(item.$1, textAlign: TextAlign.center),
              expandedAlignment: Alignment.center,
              children: [
                Padding(
                  padding: const EdgeInsets.only(bottom: 20),
                  child: SupportingText(item.$2, center: true),
                ),
              ],
            ),
          const SizedBox(height: 32),
          Icon(
            Icons.lock_outline_rounded,
            size: 20,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
          const SizedBox(height: 12),
          const SupportingText(
            'Your calls are end-to-end encrypted. Compare fingerprints in the call screen to verify the other person’s device.',
            center: true,
          ),
        ],
      ),
    ),
  );
}

class PrivacyScreen extends StatefulWidget {
  const PrivacyScreen({super.key, required this.auth});
  final AuthController auth;
  @override
  State<PrivacyScreen> createState() => _PrivacyScreenState();
}

class _PrivacyScreenState extends State<PrivacyScreen> {
  bool _loading = false;
  AuthController get auth => widget.auth;

  Future<void> _fingerprint(BuildContext context) async {
    final profile = auth.session?.profile;
    if (profile == null || _loading) return;
    setState(() => _loading = true);
    try {
      final value = await const MethodChannel('connect/audio')
          .invokeMethod<String>('identity', {
            'origin': auth.api.origin,
            'account_id': profile.accountId,
            'local_cidn': profile.cidn,
          });
      if (!context.mounted ||
          auth.session?.profile.accountId != profile.accountId) {
        return;
      }
      if (value == null || !RegExp(r'^[0-9a-f]{64}$').hasMatch(value)) {
        throw StateError('Identity unavailable');
      }
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Your Security Fingerprint'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Share this fingerprint through another trusted channel. The other person should compare it with the fingerprint shown for you in their call screen.',
                ),
                const SizedBox(height: 20),
                SelectableText(
                  [
                    for (var i = 0; i < value.length; i += 8)
                      value.substring(i, i + 8),
                  ].join(' '),
                ),
                const SizedBox(height: 20),
                const Text(
                  'Changing phones or reinstalling Connect creates a new device key. Your private key is never shared.',
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
          ],
        ),
      );
    } catch (_) {
      if (context.mounted) {
        showFeedback(
          context,
          'Could not load your security fingerprint. Please try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Privacy & Device')),
    body: SafeArea(
      child: PageContent(
        children: [
          const SectionLabel('Your Calls'),
          SurfaceCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('End-to-End Encryption'),
                const SizedBox(height: 12),
                const SupportingText(
                  'Only the phones in your call can decrypt its audio. Compare security fingerprints through another trusted channel to verify the other device. Connect does not record your calls.',
                ),
                const SizedBox(height: 12),
                TextButton.icon(
                  key: const ValueKey('show-security-fingerprint'),
                  onPressed: _loading ? null : () => _fingerprint(context),
                  icon: const Icon(Icons.key_outlined),
                  label: Text(
                    _loading ? 'Loading…' : 'Your Security Fingerprint',
                  ),
                ),
              ],
            ),
          ),
          const SectionLabel('Your Account'),
          const SurfaceCard(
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
          const SectionLabel('Device Access'),
          const SurfaceCard(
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
