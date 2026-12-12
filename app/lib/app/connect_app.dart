import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../calling/call_controller.dart';
import '../calling/call_platform.dart';
import '../calling/call_quality.dart';
import '../calling/audio_device.dart';
import '../calling/media_transport.dart';
import '../calling/voice_controller.dart';
import '../calling/signaling_models.dart';
import '../calling/signaling_transport.dart';
import '../screens/call_screen.dart';
import '../contacts/contacts.dart';
import '../screens/contacts_screen.dart';
import '../screens/new_call_screen.dart';
import '../screens/settings_screen.dart';
import '../screens/settings_pages.dart';
import '../screens/recents_screen.dart';
import '../recents/recents.dart';
import '../auth/auth_api.dart';
import '../auth/auth_controller.dart';
import '../auth/session_store.dart';
import '../screens/auth_screen.dart';
import '../screens/recovery_codes_screen.dart';
import '../ui/app_theme.dart';
import '../ui/bottom_navigation.dart';
import '../ui/components.dart';
import 'theme_preferences.dart';

class ConnectApp extends StatefulWidget {
  const ConnectApp({
    super.key,
    this.auth,
    this.calls,
    this.voice,
    this.platform,
    this.contactsStore,
    this.recentsStore,
    this.initialThemeMode = ThemeMode.system,
    this.themePreferences = const ThemePreferences(),
  });

  /// The app owns and disposes this controller, including injected instances.
  final AuthController? auth;

  /// The app owns and disposes the calling controller too.
  final CallController? calls;
  final VoiceController? voice;

  /// The app owns the platform bridge, including an injected test instance.
  final CallPlatform? platform;
  final ContactsStoreFactory? contactsStore;
  final RecentsStoreFactory? recentsStore;
  final ThemeMode initialThemeMode;
  final ThemePreferences themePreferences;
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
  late ThemeMode _themeMode;
  Future<void> _themeWrite = Future<void>.value();
  Timer? _validation;
  String? _lastToken;
  bool _hadCodes = false;
  ContactsController? _contacts;
  RecentsController? _recents;
  String? _contactsAccount;
  _TrackedCall? _tracked;

  @override
  void initState() {
    super.initState();
    _themeMode = widget.initialThemeMode;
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
          origin: _auth.api.origin,
          calls: _calls,
          audio: NativeAudioDevice(),
          connect: MediaTransport(_auth.api.baseUrl).connect,
          session: () => _auth.session,
        );
    _platform = (widget.platform ?? CallPlatform())
      ..bind(_calls, _voice, contactName: (cidn) => _contacts?.nameFor(cidn));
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
    _platform.update();
    if (!_inForeground &&
        (_calls.call == null || _calls.call!.ended) &&
        _calls.status != SignalingStatus.offline) {
      _calls.setForeground(false);
    }
    _trackCall();
    if (_inForeground && _calls.call != null && !_callRouteVisible) {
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
                PageRouteBuilder(
                  transitionDuration: Duration.zero,
                  reverseTransitionDuration: Duration.zero,
                  pageBuilder: (_, _, _) => ListenableBuilder(
                    listenable: _calls,
                    builder: (context, _) {
                      final id = _calls.call?.id;
                      if (id != null && _calls.call?.ended == false) {
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          if (context.mounted &&
                              _calls.call?.id == id &&
                              _calls.call?.ended == false &&
                              !_calls.ending) {
                            _platform.callScreenReady(id);
                          }
                        });
                      }
                      return CallScreen(
                        calls: _calls,
                        voice: _voice,
                        contacts: _contacts,
                      );
                    },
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

  /// Records each finished call once, locally, for the Recents tab.
  void _trackCall() {
    final call = _calls.call;
    final live = call != null && !call.ended;
    final tracked = _tracked;
    final samePeer =
        tracked != null &&
        call != null &&
        call.peerCidn == tracked.cidn &&
        call.incoming == tracked.incoming &&
        (tracked.id == null || call.id == tracked.id);
    final peerUsername = call?.peerUsername ?? '';
    final username = peerUsername.isNotEmpty && peerUsername.length <= 64
        ? peerUsername
        : null;
    if (tracked != null && (!live || !samePeer)) {
      _tracked = null;
      final answeredAt = tracked.answeredAt;
      final quality = _voice.qualityFor(tracked.id);
      if (quality != null) unawaited(_reportCallQuality(quality));
      unawaited(
        _recents?.add(
          CallRecord(
            cidn: tracked.cidn,
            username: (samePeer ? username : null) ?? tracked.username,
            incoming: tracked.incoming,
            answered: answeredAt != null,
            at: tracked.startedAt,
            seconds: answeredAt == null
                ? 0
                : DateTime.now().difference(answeredAt).inSeconds,
          ),
        ),
      );
    }
    if (!live) return;
    final current = _tracked ??= _TrackedCall(
      cidn: call.peerCidn,
      incoming: call.incoming,
      startedAt: DateTime.now(),
    );
    current.id ??= call.id;
    if (username != null) current.username = username;
    if (call.phase == CallPhase.accepted || call.phase == CallPhase.connected) {
      current.answeredAt ??= DateTime.now();
    }
  }

  Future<void> _reportCallQuality(CallQuality quality) async {
    if (!await const CallQualityPreferences().read() || !mounted) return;
    try {
      await _auth.api.submitCallQuality(quality.report);
    } catch (_) {
      // An optional anonymous submission must not affect call history or retry.
    }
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
      _recents?.dispose();
      _tracked = null;
      _contactsAccount = account;
      _recents = account == null
          ? null
          : RecentsController(
              widget.recentsStore?.call(_auth.api.origin, account) ??
                  SecureRecentsStore(_auth.api.origin, account),
            );
      if (_recents != null) unawaited(_recents!.load());
      _contacts = account == null
          ? null
          : ContactsController(
              widget.contactsStore?.call(_auth.api.origin, account) ??
                  SecureContactsStore(_auth.api.origin, account),
            );
      if (_contacts != null) {
        unawaited(_contacts!.load());
        _contacts!.addListener(_platform.update);
      }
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
      if (call != null && !call.ended) _callsChanged();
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
    _recents?.dispose();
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
      recents: _recents!,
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
      onThemeChanged: _changeTheme,
      onLogout: () async {
        try {
          await _auth.logout();
        } on AuthFailure catch (error) {
          if (context.mounted) showFeedback(context, error.message);
        }
      },
    );
  }

  void _changeTheme(ThemeMode mode) {
    if (mode == _themeMode) return;
    setState(() => _themeMode = mode);
    // Serialize quick changes so an older disk write cannot win over the last tap.
    _themeWrite = _themeWrite.then((_) async {
      try {
        await widget.themePreferences.write(mode);
      } catch (_) {
        final feedbackContext = _navigator.currentContext;
        if (mounted &&
            _themeMode == mode &&
            feedbackContext != null &&
            feedbackContext.mounted) {
          showFeedback(
            feedbackContext,
            'Could not save appearance. Please try again.',
          );
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    navigatorKey: _navigator,
    title: 'Connect',
    debugShowCheckedModeBanner: false,
    theme: AppTheme.light(),
    darkTheme: AppTheme.dark(),
    themeMode: _themeMode,
    builder: (context, child) {
      final theme = Theme.of(context);
      final systemBarBackground = theme.brightness == Brightness.dark
          ? theme.scaffoldBackgroundColor
          : theme.colorScheme.surfaceContainer;
      return AnnotatedRegion<SystemUiOverlayStyle>(
        value: AppTheme.overlay(theme.brightness, systemBarBackground),
        child: child!,
      );
    },
    home: Builder(builder: _home),
  );
}

class _TrackedCall {
  _TrackedCall({
    required this.cidn,
    required this.incoming,
    required this.startedAt,
  });
  final String cidn;
  final bool incoming;
  final DateTime startedAt;
  String username = '';
  String? id;
  DateTime? answeredAt;
}

class _AppHome extends StatefulWidget {
  const _AppHome({
    super.key,
    required this.username,
    required this.cidn,
    required this.contacts,
    required this.recents,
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
  final RecentsController recents;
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

class _AppHomeState extends State<_AppHome> with WidgetsBindingObserver {
  // Tab order: Keypad 0, Recents 1, Contacts 2, Settings 3.
  static const _keypad = 0, _contactsPage = 2, _settingsPage = 3;
  bool _needsCallSetup = false;
  bool _dismissedCallSetup = false;
  int _selectedPage = _keypad;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.platform.addListener(_incomingChanged);
    widget.contacts.addListener(_incomingChanged);
    unawaited(_refreshCallSetup());
  }

  void _incomingChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.platform.removeListener(_incomingChanged);
    widget.contacts.removeListener(_incomingChanged);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_refreshCallSetup());
  }

  Future<void> _refreshCallSetup() async {
    final flags = await widget.platform.capabilities();
    if (mounted) {
      setState(() {
        _needsCallSetup =
            flags['notifications'] == false ||
            flags['incoming_channel'] == false ||
            flags['microphone'] == false ||
            (flags['full_screen_settings'] == true &&
                flags['full_screen'] == false) ||
            flags['background_restricted'] == true;
      });
    }
  }

  Future<void> _openCallSetup() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => PreferencesScreen(platform: widget.platform),
      ),
    );
    if (mounted) await _refreshCallSetup();
  }

  void _dial(String cidn) {
    if (widget.calls.status == SignalingStatus.connecting) {
      showFeedback(
        context,
        'Getting calling ready. Please try again in a moment.',
      );
      return;
    }
    unawaited(widget.voice.dial(cidn));
  }

  void _select(int page) => setState(() => _selectedPage = page);

  Widget? _fab() {
    final contactsReady =
        !widget.contacts.loading &&
        !widget.contacts.busy &&
        widget.contacts.error == null;
    // Recents has no button: Keypad is already one tap away in the tab bar.
    return switch (_selectedPage) {
      _contactsPage => FloatingActionButton(
        key: const ValueKey('add-contact'),
        tooltip: 'Add Contact',
        onPressed: contactsReady
            ? () => editContact(context, widget.contacts)
            : null,
        child: const Icon(Icons.person_add_alt_outlined),
      ),
      _ => null,
    };
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: _selectedPage == _keypad,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop && _selectedPage != _keypad) _select(_keypad);
    },
    child: Scaffold(
      floatingActionButton: _fab(),
      body: SafeArea(
        bottom: false,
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
            if (_needsCallSetup &&
                !_dismissedCallSetup &&
                widget.calls.call == null)
              MaterialBanner(
                content: const Text('Review your call permissions.'),
                actions: [
                  TextButton(
                    onPressed: () => setState(() => _dismissedCallSetup = true),
                    child: const Text('Later'),
                  ),
                  TextButton(
                    key: const ValueKey('review-call-permissions'),
                    onPressed: _openCallSetup,
                    child: const Text('Review'),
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
            if (widget.calls.status == SignalingStatus.offline ||
                (widget.calls.message != null && widget.calls.call == null))
              MaterialBanner(
                content: Text(
                  widget.calls.message ??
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
                  NewCallScreen(
                    key: const ValueKey('dialer'),
                    embedded: true,
                    connecting:
                        widget.calls.status == SignalingStatus.connecting,
                    contacts: widget.contacts,
                    onDial: _dial,
                    onSaveContact: (cidn) =>
                        editContact(context, widget.contacts, cidn: cidn),
                  ),
                  RecentsScreen(
                    recents: widget.recents,
                    contacts: widget.contacts,
                    onCall: _dial,
                    username: widget.username,
                    onAvatar: () => _select(_settingsPage),
                  ),
                  ContactsScreen(
                    contacts: widget.contacts,
                    recents: widget.recents,
                    username: widget.username,
                    onCall: _dial,
                    onAvatar: () => _select(_settingsPage),
                  ),
                  SettingsScreen(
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
      bottomNavigationBar: ConnectBottomNavigation(
        selectedIndex: _selectedPage,
        onSelected: _select,
      ),
    ),
  );
}
