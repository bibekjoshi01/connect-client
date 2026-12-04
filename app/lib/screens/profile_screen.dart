import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../app/connect_scope.dart';
import '../ui/components.dart';
import '../models/app_preferences.dart';
import 'settings_pages.dart';
import '../auth/auth_controller.dart';
import 'auth_screen.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({
    super.key,
    required this.username,
    required this.cidn,
    required this.auth,
    required this.themeMode,
    required this.onEditProfile,
    required this.onThemeChanged,
    required this.onLogout,
    required this.preferences,
  });
  final String username;
  final String cidn;
  final AuthController auth;
  final ThemeMode themeMode;
  final VoidCallback onEditProfile;
  final ValueChanged<ThemeMode> onThemeChanged;
  final VoidCallback onLogout;

  final AppPreferences preferences;
  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  String get _appearance => switch (widget.themeMode) {
    ThemeMode.system => 'Use device setting',
    ThemeMode.light => 'Light',
    ThemeMode.dark => 'Dark',
  };

  Future<void> _chooseAppearance(BuildContext context) =>
      showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        useSafeArea: true,
        isScrollControlled: true,
        builder: (sheetContext) => SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                child: Text(
                  'Appearance',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              for (final option in const [
                (
                  ThemeMode.system,
                  'Use device setting',
                  CupertinoIcons.device_phone_portrait,
                ),
                (ThemeMode.light, 'Light', CupertinoIcons.sun_max),
                (ThemeMode.dark, 'Dark', CupertinoIcons.moon),
              ])
                ListTile(
                  key: ValueKey('theme-${option.$1.name}'),
                  leading: Icon(option.$3),
                  title: Text(option.$2),
                  trailing: option.$1 == widget.themeMode
                      ? Icon(
                          CupertinoIcons.check_mark,
                          color: Theme.of(context).colorScheme.primary,
                        )
                      : null,
                  selected: option.$1 == widget.themeMode,
                  onTap: () {
                    widget.onThemeChanged(option.$1);
                    Navigator.pop(sheetContext);
                  },
                ),
            ],
          ),
        ),
      );

  Future<void> _logout(BuildContext context) async {
    final reset = await confirmAction(
      context,
      title: 'Log out?',
      message: 'This revokes your session on this device. Use your CIDN and password to log in again.',
      action: 'Log out',
    );
    if (context.mounted && reset == true) widget.onLogout();
  }

  void _open(Widget page) =>
      Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => page));

  Widget _row(
    IconData icon,
    String title,
    VoidCallback action, {
    String? subtitle,
    Key? key,
  }) {
    final colors = Theme.of(context).colorScheme;
    final inline =
        MediaQuery.sizeOf(context).width >= 360 &&
        MediaQuery.textScalerOf(context).scale(17) <= 23;
    final color = switch (title) {
      'Appearance' => const Color(0xFF606775),
      'Notifications & sounds' => const Color(0xFFFF453A),
      'Privacy & device' => const Color(0xFF34A565),
      'My CIDN' => const Color(0xFF00A1A8),
      'Calling' => const Color(0xFF34C759),
      _ => const Color(0xFF007AFF),
    };
    return ListTile(
      key: key,
      minTileHeight: 54,
      leading: SettingsIcon(icon, color: color),
      title: Text(title),
      subtitle: subtitle != null && !inline ? Text(subtitle) : null,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (subtitle != null && inline) ...[
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 108),
              child: Text(
                subtitle,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodyMedium
                    ?.copyWith(color: colors.onSurfaceVariant),
              ),
            ),
            const SizedBox(width: 8),
          ],
          Icon(
            CupertinoIcons.chevron_right,
            size: 13,
            color: colors.onSurfaceVariant.withValues(alpha: .6),
          ),
        ],
      ),
      onTap: action,
    );
  }

  @override
  Widget build(BuildContext context) => PageContent(
    children: [
      SurfaceCard(
        padding: EdgeInsets.zero,
        child: ListTile(
          contentPadding: const EdgeInsets.all(20),
          leading: PersonAvatar(widget.username, radius: 30),
          title: Text(
            '@${widget.username}',
            key: const ValueKey('preview-username'),
            style: Theme.of(context).textTheme.titleLarge,
          ),
          subtitle: Text('CIDN ${widget.cidn}'),
          trailing: Icon(
            CupertinoIcons.chevron_right,
            size: 14,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
          onTap: widget.onEditProfile,
        ),
      ),
      const SectionLabel('Account'),
      SurfaceCard(
        padding: EdgeInsets.zero,
        child: Column(
          children: [
            _row(
              CupertinoIcons.person,
              'Edit profile',
              widget.onEditProfile,
              key: const ValueKey('edit-profile'),
            ),
            const Divider(indent: 58, height: .5),
            _row(
              CupertinoIcons.number,
              'My CIDN',
              () => _open(
                MyCallIdScreen(username: widget.username, cidn: widget.cidn),
              ),
              subtitle: widget.cidn,
            ),
            const Divider(indent: 58, height: .5),
            _row(
              CupertinoIcons.lock,
              'Change password',
              () => _open(
                AccountFormScreen(
                  auth: widget.auth,
                  action: AccountAction.password,
                ),
              ),
            ),
            const Divider(indent: 58, height: .5),
            _row(
              Icons.key_outlined,
              'Replace recovery codes',
              () => _open(
                AccountFormScreen(
                  auth: widget.auth,
                  action: AccountAction.codes,
                ),
              ),
            ),
          ],
        ),
      ),
      const SectionLabel('Preferences'),
      SurfaceCard(
        padding: EdgeInsets.zero,
        child: Column(
          children: [
            _row(
              CupertinoIcons.circle_lefthalf_fill,
              'Appearance',
              () => _chooseAppearance(context),
              subtitle: _appearance,
              key: const ValueKey('appearance'),
            ),
            const Divider(indent: 58, height: .5),
            ListenableBuilder(
              listenable: ConnectScope.storeOf(context),
              builder: (context, _) => _row(
                CupertinoIcons.phone,
                'Calling',
                () => _open(const CallingScreen()),
                subtitle: ConnectScope.storeOf(context).demoMode
                    ? 'Demo calls'
                    : 'Off',
                key: const ValueKey('calling-settings'),
              ),
            ),
            const Divider(indent: 58, height: .5),
            _row(
              CupertinoIcons.bell,
              'Notifications & sounds',
              () => _open(
                PreferencesScreen(
                  notifications: widget.preferences.notifications,
                  sounds: widget.preferences.keypadSounds,
                  onNotifications: (value) =>
                      setState(() => widget.preferences.notifications = value),
                  onSounds: (value) =>
                      setState(() => widget.preferences.keypadSounds = value),
                ),
              ),
            ),
          ],
        ),
      ),
      const SectionLabel('More'),
      SurfaceCard(
        padding: EdgeInsets.zero,
        child: Column(
          children: [
            _row(
              CupertinoIcons.shield,
              'Privacy & device',
              () => _open(const PrivacyScreen()),
            ),
            const Divider(indent: 58, height: .5),
            _row(
              CupertinoIcons.question_circle,
              'Help & feedback',
              () => _open(const HelpScreen()),
            ),
          ],
        ),
      ),
      const SizedBox(height: 24),
      TextButton(
        key: const ValueKey('logout'),
        onPressed: () => _logout(context),
        child: Text(
          'Log out',
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
      ),
      const SizedBox(height: 4),
      Text(
        'Connect 0.1.0 · Calling preview',
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.bodySmall
            ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
    ],
  );
}
