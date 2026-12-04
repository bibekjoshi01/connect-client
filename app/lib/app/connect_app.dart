import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart';

import '../models/app_preferences.dart';
import '../models/call_drivers.dart';
import '../models/call_session.dart';
import '../models/connect_store.dart';
import '../screens/call_preview_screen.dart';
import '../screens/contacts_screen.dart';
import '../screens/recents_screen.dart';
import '../screens/home_screen.dart';
import '../screens/new_call_screen.dart';
import '../screens/profile_screen.dart';
import '../auth/auth_api.dart';
import '../auth/auth_controller.dart';
import '../auth/session_store.dart';
import '../screens/auth_screen.dart';
import '../screens/recovery_codes_screen.dart';
import '../ui/app_theme.dart';
import '../ui/components.dart';
import 'connect_scope.dart';

class ConnectApp extends StatefulWidget {
  const ConnectApp({super.key, this.auth});

  /// The app owns and disposes this controller, including injected instances.
  final AuthController? auth;
  @override
  State<ConnectApp> createState() => _ConnectAppState();
}

class _ConnectAppState extends State<ConnectApp> with WidgetsBindingObserver {
  late final AuthController _auth;
  // Contacts, history and the call live in memory only.
  late final ConnectStore _store = ConnectStore.demo(DateTime.now());
  late final CallSession _session = CallSession(
    driver: driverForDemoMode(_store.demoMode),
    onCallEnded: _store.addCallEntry,
  );
  final _navigator = GlobalKey<NavigatorState>();
  ThemeMode _themeMode = ThemeMode.light;
  Timer? _validation;
  String? _lastToken;
  bool _hadCodes = false;

  @override
  void initState() {
    super.initState();
    final api = AuthApi();
    _auth =
        widget.auth ??
        AuthController(api: api, store: SecureSessionStore(api.origin));
    _auth.addListener(_changed);
    WidgetsBinding.instance.addObserver(this);
    unawaited(_auth.initialize());
    _validation = Timer.periodic(const Duration(seconds: 30), (_) {
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        unawaited(_auth.validateSession());
      }
    });
  }

  void _changed() {
    if (!mounted) return;
    final token = _auth.session?.token;
    final codes = _auth.pendingCodes != null;
    final closeRoutes =
        (_lastToken != null && token != _lastToken) || (codes && !_hadCodes);
    if (_lastToken != null && token == null) _signedOut();
    _lastToken = token;
    _hadCodes = codes;
    if (closeRoutes) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _navigator.currentState?.popUntil((route) => route.isFirst);
        }
      });
    }
    setState(() {});
  }

  /// Signing out ends any call and clears local data for the next account.
  void _signedOut() {
    if (_session.inCall) _session.end();
    _store.resetDemoData(DateTime.now());
    _session.replaceDriver(driverForDemoMode(_store.demoMode));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_auth.validateSession());
  }

  @override
  void dispose() {
    _validation?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _auth.removeListener(_changed);
    _auth.dispose();
    _session.dispose();
    _store.dispose();
    super.dispose();
  }

  Widget _home(BuildContext context) {
    if (_auth.initializing) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (_auth.startupError != null) {
      return Scaffold(
        body: SafeArea(
          child: PageContent(
            children: [
              const PageHeading('Open Connect'),
              Text(_auth.startupError!),
              const SizedBox(height: 20),
              FilledButton(
                onPressed: _auth.initialize,
                child: const Text('Retry'),
              ),
            ],
          ),
        ),
      );
    }
    final codes = _auth.pendingCodes;
    if (codes != null) {
      return RecoveryCodesScreen(bundle: codes, onDone: _auth.acknowledgeCodes);
    }
    final session = _auth.session;
    if (session == null) return AuthScreen(auth: _auth);
    return _AppHome(
      key: ValueKey(session.profile.accountId),
      auth: _auth,
      username: session.profile.username,
      cidn: session.profile.cidn,
      themeMode: _themeMode,
      onEditProfile: () async {
        await Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) =>
                AccountFormScreen(auth: _auth, action: AccountAction.rename),
          ),
        );
        return _auth.session?.profile.username;
      },
      onThemeChanged: (mode) => setState(() => _themeMode = mode),
      onLogout: () async {
        try {
          await _auth.logout();
        } on AuthFailure catch (error) {
          if (context.mounted) showFeedback(context, error.message);
        }
      },
    );
  }

  @override
  Widget build(BuildContext context) => ConnectScope(
    store: _store,
    session: _session,
    child: MaterialApp(
      navigatorKey: _navigator,
      title: 'Connect',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: _themeMode,
      home: Builder(builder: _home),
    ),
  );
}

class _AppHome extends StatefulWidget {
  const _AppHome({
    super.key,
    required this.username,
    required this.cidn,
    required this.auth,
    required this.themeMode,
    required this.onEditProfile,
    required this.onThemeChanged,
    required this.onLogout,
  });
  final String username;
  final String cidn;
  final AuthController auth;
  final ThemeMode themeMode;
  final Future<String?> Function() onEditProfile;
  final ValueChanged<ThemeMode> onThemeChanged;
  final VoidCallback onLogout;
  @override
  State<_AppHome> createState() => _AppHomeState();
}

class _AppHomeState extends State<_AppHome> {
  static const _keypad = 0;
  static const _recents = 1;
  static const _contacts = 2;
  final _preferences = AppPreferences();
  int _selectedPage = _keypad;
  CallSession? _session;
  CallPhase? _lastPhase;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final session = ConnectScope.sessionOf(context);
    if (!identical(session, _session)) {
      _session?.removeListener(_onSession);
      _session = session..addListener(_onSession);
      _lastPhase = session.phase;
    }
  }

  @override
  void dispose() {
    _session?.removeListener(_onSession);
    super.dispose();
  }

  /// Shows an incoming call wherever the person is in the app.
  void _onSession() {
    final phase = _session!.phase;
    final ringing = phase == CallPhase.incoming && _lastPhase != phase;
    _lastPhase = phase;
    if (ringing && mounted) openCallScreen(context);
  }

  void _select(int page) {
    if (page == _selectedPage) return;
    if (page == _recents || _selectedPage == _recents) {
      ConnectScope.storeOf(context).markMissedSeen();
    }
    setState(() => _selectedPage = page);
  }

  void _settings() => Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => _SettingsRoute(
        username: widget.username,
        cidn: widget.cidn,
        auth: widget.auth,
        themeMode: widget.themeMode,
        preferences: _preferences,
        onEditProfile: widget.onEditProfile,
        onThemeChanged: widget.onThemeChanged,
        onLogout: widget.onLogout,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: _selectedPage == _keypad,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) _select(_keypad);
    },
    child: Scaffold(
      appBar: AppBar(
        actions: [
          IconButton(
            key: const ValueKey('open-settings'),
            tooltip: 'Settings',
            icon: const Icon(CupertinoIcons.person_crop_circle),
            onPressed: _settings,
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (widget.auth.warning != null)
              MaterialBanner(
                content: Text(widget.auth.warning!),
                actions: [
                  TextButton(
                    onPressed: widget.auth.validateSession,
                    child: const Text('Retry'),
                  ),
                ],
              ),
            const OngoingCallBanner(),
            Expanded(
              child: IndexedStack(
                index: _selectedPage,
                children: [
                  const NewCallScreen(key: ValueKey('dialer'), embedded: true),
                  const RecentsScreen(),
                  const ContactsScreen(),
                  HomeScreen(
                    username: widget.username,
                    cidn: widget.cidn,
                    onBrowseContacts: () => _select(_contacts),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.3,
        child: ListenableBuilder(
          listenable: ConnectScope.storeOf(context),
          builder: (context, _) {
            final store = ConnectScope.storeOf(context);
            final missed = _selectedPage == _recents ? 0 : store.unseenMissed;
            final colors = Theme.of(context).colorScheme;
            return CupertinoTabBar(
              currentIndex: _selectedPage,
              height: 56,
              iconSize: 25,
              activeColor: colors.primary,
              inactiveColor: colors.onSurfaceVariant,
              backgroundColor: colors.surface,
              border: Border(
                top: BorderSide(color: colors.outlineVariant, width: .5),
              ),
              onTap: _select,
              items: [
                const BottomNavigationBarItem(
                  icon: Icon(
                    CupertinoIcons.circle_grid_3x3_fill,
                    key: ValueKey('keypad-tab'),
                  ),
                  label: 'Keypad',
                ),
                BottomNavigationBarItem(
                  icon: Badge(
                    isLabelVisible: missed > 0,
                    label: Text(missed > 99 ? '99+' : '$missed'),
                    child: Icon(
                      CupertinoIcons.clock_fill,
                      key: const ValueKey('recents-tab'),
                      semanticLabel: missed > 0 ? '$missed missed' : null,
                    ),
                  ),
                  label: 'Recents',
                ),
                const BottomNavigationBarItem(
                  icon: Icon(
                    CupertinoIcons.person_2_fill,
                    key: ValueKey('contacts-tab'),
                  ),
                  label: 'Contacts',
                ),
                const BottomNavigationBarItem(
                  icon: Icon(
                    CupertinoIcons.house_fill,
                    key: ValueKey('home-tab'),
                  ),
                  label: 'Home',
                ),
              ],
            );
          },
        ),
      ),
    ),
  );
}

// A route keeps settings synchronized while the app theme rebuilds above it.
class _SettingsRoute extends StatefulWidget {
  const _SettingsRoute({
    required this.username,
    required this.cidn,
    required this.auth,
    required this.themeMode,
    required this.preferences,
    required this.onEditProfile,
    required this.onThemeChanged,
    required this.onLogout,
  });
  final String username;
  final String cidn;
  final AuthController auth;
  final ThemeMode themeMode;
  final AppPreferences preferences;
  final Future<String?> Function() onEditProfile;
  final ValueChanged<ThemeMode> onThemeChanged;
  final VoidCallback onLogout;
  @override
  State<_SettingsRoute> createState() => _SettingsRouteState();
}

class _SettingsRouteState extends State<_SettingsRoute> {
  late ThemeMode _mode = widget.themeMode;
  late String _name = widget.username;
  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Theme.of(context).colorScheme.surfaceContainerLowest,
    appBar: AppBar(
      backgroundColor: Theme.of(context).colorScheme.surfaceContainerLowest,
      title: const Text('Settings'),
    ),
    body: SafeArea(
      child: ProfileScreen(
        username: _name,
        cidn: widget.cidn,
        auth: widget.auth,
        themeMode: _mode,
        preferences: widget.preferences,
        onEditProfile: () async {
          final name = await widget.onEditProfile();
          if (name != null && mounted) setState(() => _name = name);
        },
        onThemeChanged: (mode) {
          setState(() => _mode = mode);
          widget.onThemeChanged(mode);
        },
        onLogout: widget.onLogout,
      ),
    ),
  );
}
