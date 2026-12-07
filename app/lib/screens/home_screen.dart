import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../ui/app_theme.dart';

import '../ui/components.dart';
import '../ui/cidn_format.dart';
import '../calling/call_platform.dart';
import 'settings_pages.dart';
import '../auth/auth_controller.dart';
import 'auth_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.username,
    required this.cidn,
    required this.auth,
    required this.themeMode,
    required this.onEditProfile,
    required this.onThemeChanged,
    required this.onLogout,
    required this.platform,
  });
  final String username;
  final String cidn;
  final AuthController auth;
  final ThemeMode themeMode;
  final VoidCallback onEditProfile;
  final ValueChanged<ThemeMode> onThemeChanged;
  final VoidCallback onLogout;

  final CallPlatform platform;
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  String get _appearance => switch (widget.themeMode) {
    ThemeMode.system => 'System',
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
                  'Use Device Setting',
                  Icons.smartphone_rounded,
                ),
                (ThemeMode.light, 'Light', Icons.light_mode_outlined),
                (ThemeMode.dark, 'Dark', Icons.dark_mode_outlined),
              ])
                ListTile(
                  key: ValueKey('theme-${option.$1.name}'),
                  leading: Icon(option.$3),
                  title: Text(option.$2),
                  trailing: option.$1 == widget.themeMode
                      ? Icon(
                          Icons.check_rounded,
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
      title: 'Sign Out?',
      message: 'This revokes your session on this device. Use your CIDN and password to sign in again.',
      action: 'Sign Out',
    );
    if (context.mounted && reset == true) widget.onLogout();
  }

  void _open(Widget page) =>
      Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => page));

  Widget _row(
    IconData icon,
    String title,
    VoidCallback action, {
    String? value,
    Key? key,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return ListTile(
      key: key,
      minTileHeight: 56,
      contentPadding: const EdgeInsets.fromLTRB(20, 0, 16, 0),
      horizontalTitleGap: 18,
      leading: Icon(icon, size: 22, color: colors.onSurfaceVariant),
      title: Text(title, style: theme.textTheme.bodyLarge),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (value != null) ...[
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 110),
              child: Text(
                value,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ),
            const SizedBox(width: 8),
          ],
          Icon(Icons.chevron_right_rounded, size: 22, color: colors.outline),
        ],
      ),
      onTap: action,
    );
  }

  Future<void> _copyCidn() async {
    await Clipboard.setData(ClipboardData(text: widget.cidn));
    if (mounted) showFeedback(context, 'CIDN copied');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return PageContent(
      padding: const EdgeInsets.fromLTRB(16, 24, 16, 32),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 0, 20),
          child: Row(
            children: [
              Expanded(
                child: Text('Home', style: theme.textTheme.headlineMedium),
              ),
              PersonAvatar(widget.username, radius: 18),
            ],
          ),
        ),
        SurfaceCard(
          padding: EdgeInsets.zero,
          child: InkWell(
            key: const ValueKey('edit-profile'),
            onTap: widget.onEditProfile,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  PersonAvatar(widget.username, radius: 30),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.username,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.headlineSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Edit profile · Signed in',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 14),
        Material(
          borderRadius: BorderRadius.circular(24),
          clipBehavior: Clip.antiAlias,
          child: Ink(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [AppTokens.cidnStart, AppTokens.cidnEnd],
              ),
            ),
            child: InkWell(
              key: const ValueKey('my-cidn'),
              onTap: () => _open(
                MyCallIdScreen(username: widget.username, cidn: widget.cidn),
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'YOUR CIDN',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: Colors.white.withValues(alpha: .78),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              formatCidn(widget.cidn),
                              style: theme.textTheme.headlineMedium?.copyWith(
                                color: Colors.white,
                                fontWeight: FontWeight.w700,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        IconButton(
                          tooltip: 'Copy your CIDN',
                          color: Colors.white,
                          style: IconButton.styleFrom(
                            backgroundColor: Colors.white.withValues(alpha: .2),
                            fixedSize: const Size(40, 40),
                            minimumSize: const Size(40, 40),
                          ),
                          onPressed: _copyCidn,
                          icon: const Icon(Icons.copy_rounded, size: 18),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Share it so people can reach you on Connect.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: Colors.white.withValues(alpha: .85),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        const SectionLabel('Settings'),
        GroupCard(
          children: [
            _row(
              Icons.dark_mode_outlined,
              'Appearance',
              () => _chooseAppearance(context),
              value: _appearance,
              key: const ValueKey('appearance'),
            ),
            _row(
              Icons.notifications_none_rounded,
              'Notifications & sounds',
              () => _open(PreferencesScreen(platform: widget.platform)),
            ),
            _row(
              Icons.shield_outlined,
              'Privacy & device',
              () => _open(const PrivacyScreen()),
            ),
          ],
        ),
        const SectionLabel('Account'),
        GroupCard(
          children: [
            _row(
              Icons.lock_outline_rounded,
              'Change password',
              () => _open(
                AccountFormScreen(
                  auth: widget.auth,
                  action: AccountAction.password,
                ),
              ),
            ),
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
            _row(
              Icons.help_outline_rounded,
              'Help & feedback',
              () => _open(const HelpScreen()),
            ),
          ],
        ),
        const SizedBox(height: 14),
        SurfaceCard(
          padding: EdgeInsets.zero,
          child: InkWell(
            key: const ValueKey('logout'),
            onTap: widget.auth.busy ? null : () => _logout(context),
            child: SizedBox(
              height: 50,
              child: Center(
                child: Text(
                  'Sign out',
                  style: theme.textTheme.bodyLarge?.copyWith(
                    color: widget.auth.busy
                        ? colors.error.withValues(alpha: .4)
                        : colors.error,
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        Text(
          'Connect 0.1.0',
          textAlign: TextAlign.center,
          style: theme.textTheme.bodySmall?.copyWith(
            color: colors.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}
