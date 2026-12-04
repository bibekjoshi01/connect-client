import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../app/connect_scope.dart';
import '../models/call_drivers.dart';
import '../models/call_log.dart';
import '../models/call_session.dart';
import '../ui/app_theme.dart';
import '../ui/components.dart';

/// Starts a call to [cidn] and shows it. Resolves to true when the person
/// closes the screen, so the keypad can clear its input.
Future<bool> placeCall(BuildContext context, String cidn) {
  final session = ConnectScope.sessionOf(context);
  if (session.inCall) {
    showFeedback(context, 'You’re already in a call.');
  } else {
    if (session.phase == CallPhase.ended) session.reset();
    session.start(cidn);
  }
  return openCallScreen(context);
}

Route<bool>? _callRoute;

/// Shows the call screen unless it is already open.
Future<bool> openCallScreen(BuildContext context) async {
  if (_callRoute?.isActive ?? false) return false;
  final route = MaterialPageRoute<bool>(
    builder: (_) => const CallPreviewScreen(),
  );
  _callRoute = route;
  return await Navigator.of(context).push(route) ?? false;
}

String callStatus(CallSession session) => switch (session.phase) {
  CallPhase.idle => '',
  CallPhase.dialing => 'Calling…',
  CallPhase.ringing => 'Ringing…',
  CallPhase.incoming => 'Incoming voice call',
  CallPhase.connecting => 'Connecting…',
  CallPhase.active => formatCallTimer(session.elapsed),
  CallPhase.onHold => 'On hold',
  CallPhase.reconnecting => 'Reconnecting…',
  CallPhase.ended => switch (session.endReason) {
    CallEndReason.declined => 'Call declined',
    CallEndReason.busy => 'Line busy',
    CallEndReason.noAnswer => 'No answer',
    CallEndReason.unreachable || CallEndReason.failed => 'Couldn’t connect',
    CallEndReason.notConnected => 'Not connected to Connect',
    _ => 'Call ended',
  },
};

/// The demo situations that make sense at each stage of a call.
Map<DemoScenario, String> _scenariosFor(CallPhase phase) => switch (phase) {
  CallPhase.dialing || CallPhase.ringing => {
    DemoScenario.busy: 'Line busy',
    DemoScenario.noAnswer: 'No answer',
  },
  CallPhase.active || CallPhase.reconnecting => {
    DemoScenario.reconnecting: 'Reconnecting',
    DemoScenario.poorConnection: 'Poor connection',
    DemoScenario.remoteHangUp: 'Other side hangs up',
  },
  _ => const {},
};

/// The full-screen call, driven by the app's [CallSession]. In demo mode the
/// call is simulated; no call is placed and no audio is used.
class CallPreviewScreen extends StatefulWidget {
  const CallPreviewScreen({super.key});
  @override
  State<CallPreviewScreen> createState() => _CallPreviewScreenState();
}

class _CallPreviewScreenState extends State<CallPreviewScreen> {
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final phase = ConnectScope.sessionOf(context).phase;
      if (phase == CallPhase.active) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = ConnectScope.sessionOf(context);
    return Theme(
      data: AppTheme.dark(),
      child: ListenableBuilder(
        listenable: session,
        builder: (context, _) => _buildCall(context, session),
      ),
    );
  }

  Widget _buildCall(BuildContext context, CallSession session) {
    final store = ConnectScope.storeOf(context);
    final cidn = session.peerCidn ?? '';
    final name = store.contactFor(cidn)?.name;
    final phase = session.phase;
    final incoming = phase == CallPhase.incoming;
    final done = phase == CallPhase.ended || phase == CallPhase.idle;
    final failed = done && session.endReason == CallEndReason.failed;
    final driver = session.driver;
    final demo = driver is DemoCallDriver;
    final speaker = session.audioRoute == AudioRoute.speaker;
    final poor = !done && session.quality == CallQuality.poor;
    final scenarios = demo ? _scenariosFor(phase) : const {};
    return Scaffold(
      backgroundColor: const Color(0xFF22384B),
      appBar: AppBar(
        backgroundColor: const Color(0xFF22384B),
        foregroundColor: Colors.white,
        iconTheme: const IconThemeData(color: Colors.white70),
        actionsIconTheme: const IconThemeData(color: Colors.white70),
        title: Text(
          demo ? 'Demo call' : 'Call preview',
          style: Theme.of(context).textTheme.bodyMedium
              ?.copyWith(color: Colors.white70),
        ),
        actions: [
          if (demo && scenarios.isNotEmpty)
            PopupMenuButton<DemoScenario>(
              key: const ValueKey('demo-scenarios'),
              tooltip: 'Simulate',
              icon: const Icon(CupertinoIcons.ellipsis, size: 25),
              onSelected: driver.simulate,
              itemBuilder: (_) => [
                for (final entry in scenarios.entries)
                  PopupMenuItem(value: entry.key, child: Text(entry.value)),
              ],
            ),
        ],
      ),
      body: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF22384B), Color(0xFF101C29)],
          ),
        ),
        child: SafeArea(
          child: LayoutBuilder(
            builder: (context, viewport) => SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 24, 24, 20),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: (viewport.maxHeight - 44).clamp(
                    0,
                    double.infinity,
                  ),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const SizedBox(height: 12),
                        CircleAvatar(
                          radius: 38,
                          backgroundColor: Colors.white.withValues(alpha: .12),
                          foregroundColor: Colors.white,
                          child: name == null
                              ? const Icon(CupertinoIcons.person_fill, size: 34)
                              : Text(
                                  name.characters.first.toUpperCase(),
                                  textScaler: TextScaler.noScaling,
                                  style: const TextStyle(
                                    fontSize: 30,
                                    fontWeight: FontWeight.w400,
                                  ),
                                ),
                        ),
                        const SizedBox(height: 20),
                        Text(
                          name ?? 'New conversation',
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.headlineLarge
                              ?.copyWith(
                                fontWeight: FontWeight.w400,
                                color: Colors.white,
                              ),
                        ),
                        const SizedBox(height: 10),
                        Semantics(
                          liveRegion: true,
                          child: Text(
                            callStatus(session),
                            key: const ValueKey('call-status'),
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.bodyLarge
                                ?.copyWith(
                                  color: failed
                                      ? const Color(0xFFFF8A80)
                                      : Colors.white70,
                                ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          poor
                              ? 'Poor connection'
                              : name == null
                              ? cidn
                              : 'Connect Audio · $cidn',
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(
                                color: poor
                                    ? const Color(0xFFFFD60A)
                                    : Colors.white54,
                                height: 1.6,
                              ),
                        ),
                        const SizedBox(height: 28),
                      ],
                    ),
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (!incoming && !done)
                          Wrap(
                            alignment: WrapAlignment.center,
                            spacing: 44,
                            runSpacing: 24,
                            children: [
                              _CallAction(
                                controlKey: const ValueKey('mute-control'),
                                selected: session.muted,
                                icon: session.muted
                                    ? CupertinoIcons.mic_slash_fill
                                    : CupertinoIcons.mic_fill,
                                label: session.muted ? 'Unmute' : 'Mute',
                                onTap: session.toggleMute,
                              ),
                              _CallAction(
                                controlKey: const ValueKey('speaker-control'),
                                selected: speaker,
                                icon: speaker
                                    ? CupertinoIcons.speaker_2_fill
                                    : CupertinoIcons.speaker_1_fill,
                                label: 'Speaker',
                                onTap: () => session.setAudioRoute(
                                  speaker
                                      ? AudioRoute.earpiece
                                      : AudioRoute.speaker,
                                ),
                              ),
                            ],
                          ),
                        if (done) ...[
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 280),
                            child: Text(
                              _endMessage(session.endReason),
                              textAlign: TextAlign.center,
                              style: Theme.of(context).textTheme.bodyMedium
                                  ?.copyWith(color: Colors.white70),
                            ),
                          ),
                          const SizedBox(height: 24),
                          if (cidn.isNotEmpty)
                            FilledButton.icon(
                              key: const ValueKey('call-again'),
                              style: FilledButton.styleFrom(
                                backgroundColor: AppTheme.callColor,
                                foregroundColor: Colors.white,
                              ),
                              onPressed: () {
                                session.reset();
                                session.start(cidn);
                              },
                              icon: const Icon(
                                CupertinoIcons.arrow_clockwise,
                                size: 20,
                              ),
                              label: const Text('Call again'),
                            ),
                        ],
                        const SizedBox(height: 28),
                      ],
                    ),
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (!done)
                          Wrap(
                            alignment: WrapAlignment.center,
                            spacing: 64,
                            runSpacing: 24,
                            children: [
                              _CallAction(
                                controlKey: const ValueKey('end-call'),
                                icon: CupertinoIcons.phone_down_fill,
                                label: incoming ? 'Decline' : 'End',
                                color: const Color(0xFFFF453A),
                                onTap: session.end,
                              ),
                              if (incoming)
                                _CallAction(
                                  controlKey: const ValueKey('accept-call'),
                                  icon: CupertinoIcons.phone_fill,
                                  label: 'Accept',
                                  color: AppTheme.callColor,
                                  onTap: session.accept,
                                ),
                            ],
                          ),
                        const SizedBox(height: 16),
                        TextButton(
                          key: const ValueKey('close-call-preview'),
                          style: TextButton.styleFrom(
                            foregroundColor: Colors.white70,
                          ),
                          onPressed: () => Navigator.pop(context, true),
                          child: Text(done ? 'Close' : 'Hide call'),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Not connected',
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: Colors.white70),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          demo
                              ? 'Demo call. No call is placed and no audio is used.'
                              : 'Design preview only. No call is placed and no audio is used.',
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(fontSize: 12, color: Colors.white54),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

String _endMessage(CallEndReason? reason) => switch (reason) {
  CallEndReason.busy => 'They’re in another conversation. Try again later.',
  CallEndReason.noAnswer => 'They didn’t answer. Try again later.',
  CallEndReason.notConnected => 'Calling isn’t connected yet. Turn on demo calls in Settings to try the call screen.',
  CallEndReason.failed || CallEndReason.unreachable =>
    'The other person could not be reached. Try again when you’re ready.',
  CallEndReason.declined => 'The call was declined.',
  _ => 'Thanks for trying the call preview.',
};

class _CallAction extends StatelessWidget {
  const _CallAction({
    required this.controlKey,
    this.selected = false,
    required this.icon,
    required this.label,
    required this.onTap,
    this.color,
  });
  final Key controlKey;
  final bool selected;
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Color? color;
  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      IconButton.filledTonal(
        key: controlKey,
        isSelected: selected,
        tooltip: label,
        onPressed: onTap,
        style: IconButton.styleFrom(
          backgroundColor: selected
              ? Colors.white
              : color ?? Colors.white.withValues(alpha: .16),
          foregroundColor: selected ? Colors.black : Colors.white,
          fixedSize: const Size(72, 72),
          shape: const CircleBorder(),
        ),
        icon: Icon(icon, size: 29),
      ),
      const SizedBox(height: 10),
      Text(
        label,
        style: Theme.of(context).textTheme.bodyMedium
            ?.copyWith(color: Colors.white),
      ),
    ],
  );
}

/// A thin green bar, like the system call indicator, shown while a call
/// continues behind other screens.
class OngoingCallBanner extends StatefulWidget {
  const OngoingCallBanner({super.key});
  @override
  State<OngoingCallBanner> createState() => _OngoingCallBannerState();
}

class _OngoingCallBannerState extends State<OngoingCallBanner> {
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      if (ConnectScope.sessionOf(context).phase == CallPhase.active) {
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = ConnectScope.sessionOf(context);
    final store = ConnectScope.storeOf(context);
    return ListenableBuilder(
      listenable: session,
      builder: (context, _) {
        if (!session.inCall) return const SizedBox.shrink();
        final cidn = session.peerCidn ?? '';
        final name = store.contactFor(cidn)?.name ?? cidn;
        // Capped like the tab bar so the one-line bar fits at large text.
        return MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.3,
          child: Material(
            color: AppTheme.callColor,
            child: InkWell(
              key: const ValueKey('ongoing-call'),
              onTap: () => openCallScreen(context),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 9,
                ),
                child: Row(
                  children: [
                    const Icon(
                      CupertinoIcons.phone_fill,
                      size: 16,
                      color: Colors.white,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        '$name · ${callStatus(session)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Text(
                      'Return',
                      style: Theme.of(context).textTheme.bodyMedium
                          ?.copyWith(color: Colors.white),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
