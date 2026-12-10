import 'package:flutter/material.dart';

import '../calling/call_quality.dart';

import 'package:flutter/services.dart';

import '../ui/components.dart';
import '../ui/cidn_format.dart';
import '../calling/call_platform.dart';
import '../auth/auth_controller.dart';
import '../calling/verification_emojis.dart';
import '../ui/verification_emojis.dart';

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

  Future<void> _requestPermission(
    Future<bool> Function() request,
    String message,
    VoidCallback openSettings,
  ) async {
    setState(() => _busy = true);
    final allowed = await request();
    await _refresh();
    if (mounted) {
      setState(() => _busy = false);
      if (!allowed) {
        final messenger = ScaffoldMessenger.of(context);
        messenger.hideCurrentSnackBar();
        messenger.showSnackBar(
          SnackBar(
            content: Text(message),
            action: SnackBarAction(label: 'Settings', onPressed: openSettings),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Notifications & Sounds')),
    body: SafeArea(
      child: PageContent(
        children: [
          const SectionLabel('Call Setup'),
          GroupCard(
            children: [
              ListTile(
                key: const ValueKey('enable-call-notifications'),
                leading: const Icon(Icons.notifications_none_rounded),
                title: const Text('Call Notifications'),
                subtitle: Text(
                  _flags['notifications'] == true &&
                          _flags['incoming_channel'] != false
                      ? 'On'
                      : 'Allow incoming call alerts.',
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: !_busy && widget.platform.enabled
                    ? switch ((
                        _flags['notifications'],
                        _flags['incoming_channel'],
                      )) {
                        (true, false) => widget.platform.ringtoneSettings,
                        (true, _) => widget.platform.settings,
                        _ => () => _requestPermission(
                          widget.platform.enableNotifications,
                          'Allow notifications to receive call alerts.',
                          widget.platform.settings,
                        ),
                      }
                    : null,
              ),
              ListTile(
                key: const ValueKey('enable-call-microphone'),
                leading: const Icon(Icons.mic_none_rounded),
                title: const Text('Microphone'),
                subtitle: Text(
                  _flags['microphone'] == true
                      ? 'Allowed'
                      : 'Allow so people can hear you on calls.',
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: !_busy && widget.platform.enabled
                    ? (_flags['microphone'] == true
                          ? widget.platform.appSettings
                          : () => _requestPermission(
                              widget.platform.enableMicrophone,
                              'Allow the microphone to talk on calls.',
                              widget.platform.appSettings,
                            ))
                    : null,
              ),
              ListTile(
                leading: const Icon(Icons.lock_outline_rounded),
                title: const Text('Lock Screen'),
                subtitle: Text(
                  _flags['full_screen'] == true
                      ? 'Full-screen alerts allowed'
                      : 'Allow incoming calls to appear full screen.',
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap:
                    widget.platform.enabled &&
                        _flags['full_screen_settings'] == true
                    ? widget.platform.fullScreenSettings
                    : null,
              ),
              ListTile(
                leading: const Icon(Icons.battery_charging_full_rounded),
                title: const Text('Background Activity'),
                subtitle: Text(
                  _flags['background_restricted'] == true
                      ? 'Restricted. Allow background activity under Battery.'
                      : 'Check Battery settings if calls arrive late.',
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: widget.platform.enabled
                    ? widget.platform.appSettings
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
                  'Tones while calling and when a call ends.',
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
              title: Text(item.$1, textAlign: TextAlign.left),
              expandedAlignment: Alignment.centerLeft,
              expandedCrossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(bottom: 20),
                  child: SupportingText(item.$2),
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
            'Your calls are end-to-end encrypted. Compare the emojis on both call screens to verify your connection.',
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
          title: const Text('Your Device Emojis'),
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 24,
            vertical: 24,
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'If a contact sees a warning that your device has changed, compare all 12 emojis with them in person or through another way you already trust, outside the call.',
                ),
                const SizedBox(height: 20),
                VerificationEmojis(code: deviceComparison(value)),
                const SizedBox(height: 20),
                const Text(
                  'These emojis identify your Connect account on this phone. They change if you switch phones or reinstall Connect. To check a call, use Compare Call Emojis on the call screen.',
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
          'Could not load your device emojis. Please try again.',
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
          const SurfaceCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('End-to-End Encryption'),
                SizedBox(height: 12),
                SupportingText(
                  'Your calls are end-to-end encrypted. Connect’s servers cannot hear your conversations, and the app does not record them.',
                ),
                SizedBox(height: 16),
                Text('Check Your Connection'),
                SizedBox(height: 12),
                SupportingText(
                  'During a call, open Compare Call Emojis on both phones. Compare all 12 in person or through another way you already trust, outside the call. Call emojis change with each new connection.',
                ),
              ],
            ),
          ),
          const SectionLabel('Your Data'),
          const SurfaceCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Contacts & Call History'),
                SizedBox(height: 12),
                SupportingText(
                  'Your contacts and call history stay securely on this phone. They are not uploaded or synced to other devices.',
                ),
                SizedBox(height: 12),
                SupportingText(
                  'Connect uses your account and connection details to set up calls.',
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          const _CallQualityReporting(),
          const SectionLabel('Your Account'),
          const SurfaceCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Recovery Codes'),
                SizedBox(height: 12),
                SupportingText(
                  'Keep your recovery codes somewhere safe. You’ll need one to recover your account if you forget your CIDN or password.',
                ),
              ],
            ),
          ),
          const SectionLabel('Your Device'),
          SurfaceCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('One Phone at a Time'),
                const SizedBox(height: 12),
                const SupportingText(
                  'Logging in on another phone signs you out here. You’ll be asked to log in again after seven days.',
                ),
                const SizedBox(height: 16),
                const Text('Confirm a Changed Device'),
                const SizedBox(height: 12),
                const SupportingText(
                  'If a contact sees a warning that your device has changed, use your device emojis to help them check it with you.',
                ),
                const SizedBox(height: 12),
                TextButton.icon(
                  key: const ValueKey('show-security-fingerprint'),
                  onPressed: _loading ? null : () => _fingerprint(context),
                  icon: const Icon(Icons.verified_user_outlined),
                  label: Text(_loading ? 'Loading…' : 'Your Device Emojis'),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

class _CallQualityReporting extends StatefulWidget {
  const _CallQualityReporting();

  @override
  State<_CallQualityReporting> createState() => _CallQualityReportingState();
}

class _CallQualityReportingState extends State<_CallQualityReporting> {
  final _preferences = const CallQualityPreferences();
  bool _enabled = false;
  bool _busy = true;

  @override
  void initState() {
    super.initState();
    _preferences.read().then((enabled) {
      if (mounted) {
        setState(() {
          _enabled = enabled;
          _busy = false;
        });
      }
    });
  }

  Future<void> _change(bool enabled) async {
    setState(() => _busy = true);
    try {
      if (!await _preferences.write(enabled)) {
        throw StateError('Preference unavailable');
      }
      if (mounted) setState(() => _enabled = enabled);
    } catch (_) {
      if (mounted) showFeedback(context, 'Could not save your preference.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => GroupCard(
    children: [
      SwitchListTile(
        title: const Text('Share Anonymous Call Quality'),
        subtitle: const Text(
          'Send approximate delay, loss and voice quality measurements to help improve calls.',
        ),
        value: _enabled,
        onChanged: _busy ? null : _change,
      ),
    ],
  );
}
