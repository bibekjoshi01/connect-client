import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart';

import '../calling/call_controller.dart';
import '../calling/call_platform.dart';
import '../calling/audio_device.dart';
import '../calling/media_transport.dart';
import '../calling/voice_controller.dart';
import '../calling/signaling_models.dart';
import '../calling/signaling_transport.dart';
import '../screens/call_screen.dart';
import '../contacts/contacts.dart';
import '../screens/contacts_screen.dart';
import '../screens/new_call_screen.dart';
import '../screens/more_screen.dart';
import '../auth/auth_api.dart';
import '../auth/auth_controller.dart';
import '../auth/session_store.dart';
import '../screens/auth_screen.dart';
import '../screens/recovery_codes_screen.dart';
import '../ui/app_theme.dart';
import '../ui/components.dart';

class ConnectApp extends StatefulWidget {
  const ConnectApp({
    super.key,
    this.auth,
    this.calls,
    this.voice,
    this.contactsStore,
  });

  /// The app owns and disposes this controller, including injected instances.
  final AuthController? auth;

  /// The app owns and disposes the calling controller too.
  final CallController? calls;
  final VoiceController? voice;
  final ContactsStoreFactory? contactsStore;
  @override
  State<ConnectApp> createState() => _ConnectAppState();
}

class _ConnectAppState extends State<ConnectApp> with WidgetsBindingObserver {
  late final AuthController _auth;
  late final CallController _calls;
  late final VoiceController _voice;
  late final CallPlatform _platform;
  bool _callRouteVisible = false;
  bool _inForeground = true;
  final _navigator = GlobalKey<NavigatorState>();
  ThemeMode _themeMode = ThemeMode.light;
  Timer? _validation;
  String? _lastToken;
  bool _hadCodes = false;
  ContactsController? _contacts;
  String? _contactsAccount;

  @override
  void initState() {
    super.initState();
    final api = AuthApi();
    _auth =
        widget.auth ??
        AuthController(api: api, store: SecureSessionStore(api.origin));
    _calls =
        widget.calls ??
        CallController(
          connect: SignalingTransport(baseUrl: _auth.api.baseUrl).connect,
          onSessionCheck: () => unawaited(_auth.validateSession()),
        );
    _voice =
        widget.voice ??
        VoiceController(
          calls: _calls,
          audio: NativeAudioDevice(),
          connect: MediaTransport(_auth.api.baseUrl).connect,
          session: () => _auth.session,
        );
    _platform = CallPlatform()..bind(_calls, _voice);
    _voice.addListener(_voiceChanged);
    _calls.addListener(_callsChanged);
    _auth.addListener(_changed);
    WidgetsBinding.instance.addObserver(this);
    _platform.onForeground = _hostForeground;
    unawaited(() async {
      final foreground = await _platform.isForeground();
      if (!mounted) return;
      _hostForeground(foreground);
      await _auth.initialize();
    }());
    _validation = Timer.periodic(const Duration(seconds: 30), (_) {
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        unawaited(_auth.validateSession());
      }
    });
  }

  void _voiceChanged() {
    if (mounted) {
      _platform.update();
      setState(() {});
    }
  }

  void _callsChanged() {
    if (!mounted) return;
    if (!_inForeground &&
        (_calls.call == null || _calls.call!.ended) &&
        _calls.status != SignalingStatus.offline) {
      _calls.setForeground(false);
    }
    _platform.update();
    if (_calls.call != null && !_callRouteVisible) {
      _callRouteVisible = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final navigator = _navigator.currentState;
        if (_calls.call == null || navigator == null) {
          _callRouteVisible = false;
          return;
        }
        unawaited(
          navigator
              .push<void>(
                MaterialPageRoute(
                  builder: (_) => CallScreen(
                    calls: _calls,
                    voice: _voice,
                    contacts: _contacts,
                  ),
                ),
              )
              .then((_) {
                _callRouteVisible = false;
                if (mounted && _calls.call != null) _callsChanged();
              }),
        );
      });
    }
    setState(() {});
  }

  void _changed() {
    if (!mounted) return;
    final token = _auth.session?.token;
    final codes = _auth.pendingCodes != null;
    final account = _auth.initializing || codes
        ? null
        : _auth.session?.profile.accountId;
    if (_contactsAccount != account) {
      _contacts?.dispose();
      _contactsAccount = account;
      _contacts = account == null
          ? null
          : ContactsController(
              widget.contactsStore?.call(_auth.api.origin, account) ??
                  SecureContactsStore(_auth.api.origin, account),
            );
      if (_contacts != null) unawaited(_contacts!.load());
    }
    _calls.setSession(_auth.initializing || codes ? null : _auth.session);
    unawaited(
      _platform.session(
        _auth.initializing || codes ? null : _auth.session,
        _auth.api,
      ),
    );
    final closeRoutes =
        (_lastToken != null && token != _lastToken) || (codes && !_hadCodes);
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

  void _hostForeground(bool value) {
    _inForeground = value;
    _platform.setForeground(value);
    final call = _calls.call;
    if (value || call == null || call.ended) _calls.setForeground(value);
    if (value) {
      unawaited(_auth.validateSession());
      unawaited(_platform.session(_auth.session, _auth.api));
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_auth.validateSession());
      _hostForeground(true);
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _hostForeground(false);
    }
  }

  @override
  void dispose() {
    _validation?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _platform.dispose();
    _voice.removeListener(_voiceChanged);
    _voice.dispose();
    _calls.removeListener(_callsChanged);
    _calls.dispose();
    _auth.removeListener(_changed);
    _auth.dispose();
    _contacts?.dispose();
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
      calls: _calls,
      voice: _voice,
      platform: _platform,
      username: session.profile.username,
      cidn: session.profile.cidn,
      contacts: _contacts!,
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
  Widget build(BuildContext context) => MaterialApp(
    navigatorKey: _navigator,
    title: 'Connect',
    debugShowCheckedModeBanner: false,
    theme: AppTheme.light(),
    darkTheme: AppTheme.dark(),
    themeMode: _themeMode,
    home: Builder(builder: _home),
  );
}

class _AppHome extends StatefulWidget {
  const _AppHome({
    super.key,
    required this.username,
    required this.cidn,
    required this.contacts,
    required this.auth,
    required this.calls,
    required this.voice,
    required this.platform,
    required this.themeMode,
    required this.onEditProfile,
    required this.onThemeChanged,
    required this.onLogout,
  });
  final String username;
  final String cidn;
  final ContactsController contacts;
  final AuthController auth;
  final CallController calls;
  final VoiceController voice;
  final CallPlatform platform;
  final ThemeMode themeMode;
  final Future<String?> Function() onEditProfile;
  final ValueChanged<ThemeMode> onThemeChanged;
  final VoidCallback onLogout;
  @override
  State<_AppHome> createState() => _AppHomeState();
}

class _AppHomeState extends State<_AppHome> {
  bool _needsNotifications = false;
  @override
  void initState() {
    super.initState();
    widget.platform.addListener(_incomingChanged);
    widget.contacts.addListener(_incomingChanged);
    unawaited(_refreshNotifications());
  }

  void _incomingChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.platform.removeListener(_incomingChanged);
    widget.contacts.removeListener(_incomingChanged);
    super.dispose();
  }

  Future<void> _refreshNotifications() async {
    final flags = await widget.platform.capabilities();
    if (mounted) {
      setState(() => _needsNotifications = flags['notifications'] == false);
    }
  }

  Future<void> _enableCalls() async {
    await widget.platform.enableNotifications();
    await _refreshNotifications();
    if (_needsNotifications && mounted) {
      showFeedback(
        context,
        'Allow call notifications in Android settings to receive incoming calls.',
      );
    }
  }

  int _selectedPage = 1;

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: _selectedPage == 1,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop && _selectedPage != 1) setState(() => _selectedPage = 1);
    },
    child: Scaffold(
      appBar: _selectedPage == 1
          ? null
          : AppBar(
              title: Text(_selectedPage == 0 ? 'Contacts' : 'More'),
              actions: _selectedPage != 0
                  ? null
                  : [
                      IconButton(
                        key: const ValueKey('add-contact'),
                        tooltip: 'Add Contact',
                        icon: const Icon(CupertinoIcons.person_badge_plus),
                        onPressed:
                            widget.contacts.loading ||
                                widget.contacts.busy ||
                                widget.contacts.error != null
                            ? null
                            : () => editContact(context, widget.contacts),
                      ),
                      const SizedBox(width: 8),
                    ],
            ),
      body: SafeArea(
        child: Column(
          children: [
            if (widget.platform.enabled &&
                widget.platform.registrationState ==
                    PushRegistrationState.failed)
              MaterialBanner(
                content: const Text(
                  'Incoming calls are not ready. Check your connection and retry.',
                ),
                actions: [
                  TextButton(
                    onPressed: widget.platform.retryRegistration,
                    child: const Text('Retry'),
                  ),
                ],
              ),
            if (_needsNotifications)
              MaterialBanner(
                content: const Text('Enable notifications for incoming calls.'),
                actions: [
                  TextButton(
                    onPressed: _enableCalls,
                    child: const Text('Enable'),
                  ),
                ],
              ),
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
            if (widget.calls.status != SignalingStatus.ready ||
                (widget.calls.message != null && widget.calls.call == null))
              MaterialBanner(
                content: Text(
                  widget.calls.status == SignalingStatus.connecting
                      ? 'Connecting for calls…'
                      : widget.calls.message ??
                            'Calling is unavailable. Connect and try again.',
                ),
                actions: [
                  TextButton(
                    key: const ValueKey('reconnect-calls'),
                    onPressed: widget.calls.status == SignalingStatus.connecting
                        ? null
                        : widget.calls.status == SignalingStatus.ready
                        ? widget.calls.clearMessage
                        : widget.calls.reconnect,
                    child: Text(
                      widget.calls.status == SignalingStatus.ready
                          ? 'Dismiss'
                          : 'Connect',
                    ),
                  ),
                ],
              ),
            Expanded(
              child: IndexedStack(
                index: _selectedPage,
                children: [
                  ContactsScreen(
                    contacts: widget.contacts,
                    onCall: (cidn) => unawaited(widget.voice.dial(cidn)),
                  ),
                  NewCallScreen(
                    key: const ValueKey('dialer'),
                    embedded: true,
                    onDial: (cidn) => unawaited(widget.voice.dial(cidn)),
                    onSaveContact: (cidn) =>
                        editContact(context, widget.contacts, cidn: cidn),
                  ),
                  MoreScreen(
                    username: widget.username,
                    cidn: widget.cidn,
                    auth: widget.auth,
                    themeMode: widget.themeMode,
                    platform: widget.platform,
                    onEditProfile: () => unawaited(widget.onEditProfile()),
                    onThemeChanged: widget.onThemeChanged,
                    onLogout: widget.onLogout,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.3,
        child: CupertinoTabBar(
          currentIndex: _selectedPage,
          height: 56,
          iconSize: 25,
          activeColor: Theme.of(context).colorScheme.primary,
          inactiveColor: Theme.of(context).colorScheme.onSurfaceVariant,
          backgroundColor: Theme.of(context).colorScheme.surface,
          border: Border(
            top: BorderSide(
              color: Theme.of(context).colorScheme.outlineVariant,
              width: .5,
            ),
          ),
          onTap: (index) => setState(() => _selectedPage = index),
          items: const [
            BottomNavigationBarItem(
              icon: Icon(
                CupertinoIcons.person_2_fill,
                key: ValueKey('contacts-tab'),
              ),
              label: 'Contacts',
            ),
            BottomNavigationBarItem(
              icon: Icon(
                CupertinoIcons.circle_grid_3x3_fill,
                key: ValueKey('keypad-tab'),
              ),
              label: 'Keypad',
            ),
            BottomNavigationBarItem(
              icon: Icon(
                CupertinoIcons.person_crop_circle,
                key: ValueKey('more-tab'),
              ),
              label: 'More',
            ),
          ],
        ),
      ),
    ),
  );
}
