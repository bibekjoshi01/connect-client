import 'dart:async';

import 'package:flutter/material.dart';

import '../calling/call_controller.dart';
import '../calling/voice_controller.dart';
import '../calling/signaling_models.dart';
import '../calling/speech_detection.dart';
import '../contacts/contacts.dart';
import '../ui/app_theme.dart';
import '../ui/cidn_format.dart';
import '../ui/components.dart';
import '../ui/verification_emojis.dart';

class CallScreen extends StatelessWidget {
  const CallScreen({
    super.key,
    required this.calls,
    required this.voice,
    this.contacts,
  });
  final CallController calls;
  final VoiceController voice;
  final ContactsController? contacts;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([calls, voice, ?contacts]),
    builder: (context, _) {
      final call = calls.call;
      final savedName = call == null ? null : contacts?.nameFor(call.peerCidn);
      final done = call == null || call.ended;
      final incoming =
          call?.incoming == true && call?.phase == CallPhase.ringing;
      final status = calls.ending && !done
          ? 'Ending call…'
          : switch (call?.phase) {
              CallPhase.inviting => 'Calling…',
              CallPhase.ringing =>
                incoming
                    ? 'Incoming call'
                    : call?.alerted == true
                    ? 'Ringing…'
                    : 'Calling…',
              CallPhase.accepted || CallPhase.connected =>
                voice.reconnecting
                    ? 'Reconnecting…'
                    : voice.status == VoiceStatus.active
                    ? 'Connected · ${formatCallDuration(voice.elapsed)}'
                    : 'Connecting audio…',
              _ => _endText(call?.reason),
            };
      final peerName =
          savedName ??
          (call?.peerUsername.isNotEmpty == true
              ? '@${call!.peerUsername}'
              : call == null
              ? 'Connect'
              : formatCidn(call.peerCidn));
      final peerDetail = call == null
          ? null
          : savedName != null && call.peerUsername.isNotEmpty
          ? '@${call.peerUsername} · ${formatCidn(call.peerCidn)}'
          : savedName != null || call.peerUsername.isNotEmpty
          ? formatCidn(call.peerCidn)
          : null;
      final comparison = voice.status == VoiceStatus.active && !done
          ? voice.security?.comparison
          : null;
      final detection =
          voice.status == VoiceStatus.active && !done && !calls.ending
          ? voice.speechDetection
          : null;
      final note =
          voice.message ??
          (done
              ? 'Call finished'
              : voice.security != null
              ? 'End-to-end encrypted'
              : 'Securing your call…');
      const white70 = Color(0xB3FFFFFF);
      return PopScope(
        canPop: done,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) calls.dismiss();
        },
        child: Theme(
          data: AppTheme.dark(),
          child: Scaffold(
            backgroundColor: AppTokens.callBottom,
            body: _CallBackdrop(
              child: SafeArea(
                child: LayoutBuilder(
                  builder: (context, viewport) {
                    final landscape = viewport.maxWidth > viewport.maxHeight;
                    final compact = viewport.maxHeight < 700;
                    final header = Column(
                      children: [
                        _Pill(text: note),
                        if (comparison != null) ...[
                          const SizedBox(height: 10),
                          VerificationEmojis(
                            key: const ValueKey('security-emojis'),
                            code: comparison,
                          ),
                        ],
                        const SizedBox(height: 22),
                        if (incoming) ...[
                          Text(
                            status,
                            key: const ValueKey('call-status'),
                            style: const TextStyle(
                              fontSize: 13,
                              color: white70,
                            ),
                          ),
                          const SizedBox(height: 6),
                        ] else ...[
                          PersonAvatar(
                            savedName ??
                                (call?.peerUsername.isNotEmpty == true
                                    ? call!.peerUsername
                                    : call?.peerCidn ?? 'Connect'),
                            radius: 52,
                            tint: avatarTint(call?.peerCidn ?? ''),
                          ),
                          const SizedBox(height: 24),
                        ],
                        Text(
                          peerName,
                          key: const ValueKey('call-peer'),
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 34,
                            height: 1.2,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -.5,
                            color: Colors.white,
                          ),
                        ),
                        if (peerDetail != null) ...[
                          const SizedBox(height: 6),
                          Text(
                            peerDetail,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 15,
                              color: white70,
                            ),
                          ),
                        ],
                        if (!incoming) ...[
                          const SizedBox(height: 8),
                          Text(
                            status,
                            key: const ValueKey('call-status'),
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w500,
                              fontFeatures: [FontFeature.tabularFigures()],
                              color: white70,
                            ),
                          ),
                        ],
                        if (calls.message != null) ...[
                          const SizedBox(height: 12),
                          Text(
                            calls.message!,
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: white70),
                          ),
                        ],
                        if (detection?.score != null) ...[
                          const SizedBox(height: 12),
                          Semantics(
                            liveRegion: true,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: const Color(0x26FFBE73),
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: const Padding(
                                padding: EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 8,
                                ),
                                child: Text(
                                  'Possible Synthetic Speech',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    color: Color(0xFFFFD5A4),
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ] else if (detection?.unavailable == true) ...[
                          const SizedBox(height: 8),
                          const Text(
                            'Speech detection unavailable',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: white70),
                          ),
                        ] else if (detection?.input case final input?) ...[
                          const SizedBox(height: 8),
                          Text(
                            switch (input) {
                              SpeechInputState.waiting =>
                                'Waiting for Clear Incoming Speech',
                              SpeechInputState.checking =>
                                'Speech Detection Active',
                              SpeechInputState.interrupted =>
                                'Speech Detection Paused · Unstable Audio',
                            },
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: white70),
                          ),
                        ],
                        if (incoming) ...[
                          const SizedBox(height: 36),
                          _RingedAvatar(
                            name:
                                savedName ??
                                (call!.peerUsername.isNotEmpty
                                    ? call.peerUsername
                                    : call.peerCidn),
                            tint: avatarTint(call!.peerCidn),
                          ),
                        ],
                      ],
                    );
                    final actions = Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (done)
                          Padding(
                            padding: EdgeInsets.zero,
                            child: SizedBox(
                              width: double.infinity,
                              child: FilledButton(
                                key: const ValueKey('close-call'),
                                onPressed: () => Navigator.of(context).pop(),
                                child: const Text('Back'),
                              ),
                            ),
                          )
                        else if (incoming)
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: _RoundAction(
                                  controlKey: const ValueKey('end-call'),
                                  label: 'Decline',
                                  icon: Icons.call_end_rounded,
                                  color: AppTheme.endColor,
                                  onPressed: calls.ending || calls.busy
                                      ? null
                                      : calls.end,
                                ),
                              ),
                              Expanded(
                                child: _RoundAction(
                                  controlKey: const ValueKey('accept-call'),
                                  label: 'Answer',
                                  icon: Icons.call_rounded,
                                  color: AppTheme.callColor,
                                  onPressed:
                                      calls.ending ||
                                          calls.busy ||
                                          voice.permissionPending
                                      ? null
                                      : () => unawaited(voice.accept()),
                                ),
                              ),
                            ],
                          )
                        else
                          Padding(
                            padding: EdgeInsets.zero,
                            child: Column(
                              children: [
                                if (voice.canControlAudio)
                                  Padding(
                                    padding: EdgeInsets.only(
                                      bottom: compact ? 20 : 40,
                                    ),
                                    child: Wrap(
                                      alignment: WrapAlignment.center,
                                      spacing: 30,
                                      runSpacing: 24,
                                      children: [
                                        _CallButton(
                                          controlKey: const ValueKey(
                                            'mute-control',
                                          ),
                                          label: 'Mute',
                                          tooltip: voice.systemMuted
                                              ? 'Muted by Android'
                                              : voice.muted
                                              ? 'Unmute'
                                              : 'Mute',
                                          icon: voice.muted
                                              ? Icons.mic_off_outlined
                                              : Icons.mic_none_outlined,
                                          active: voice.muted,
                                          onPressed:
                                              voice.controlsBusy ||
                                                  voice.systemMuted
                                              ? null
                                              : () => unawaited(
                                                  voice.toggleMute(),
                                                ),
                                        ),
                                        _CallButton(
                                          controlKey: const ValueKey(
                                            'speaker-control',
                                          ),
                                          label: 'Speaker',
                                          tooltip: voice.speaker
                                              ? 'Turn speaker off'
                                              : 'Turn speaker on',
                                          icon: Icons.volume_up_outlined,
                                          active: voice.speaker,
                                          onPressed: voice.controlsBusy
                                              ? null
                                              : () => unawaited(
                                                  voice.toggleSpeaker(),
                                                ),
                                        ),
                                      ],
                                    ),
                                  ),
                                IconButton.filled(
                                  key: const ValueKey('end-call'),
                                  tooltip:
                                      call.phase == CallPhase.accepted ||
                                          call.phase == CallPhase.connected
                                      ? 'End call'
                                      : 'Cancel',
                                  onPressed:
                                      calls.ending ||
                                          calls.busy &&
                                              call.phase != CallPhase.inviting
                                      ? null
                                      : calls.end,
                                  style: IconButton.styleFrom(
                                    backgroundColor: AppTheme.endColor,
                                    foregroundColor: Colors.white,
                                    disabledBackgroundColor: AppTheme.endColor
                                        .withValues(alpha: .4),
                                    fixedSize: const Size(120, 68),
                                    shape: const StadiumBorder(),
                                  ),
                                  icon: const Icon(
                                    Icons.call_end_rounded,
                                    size: 34,
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    );
                    return Padding(
                      padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
                      child: Flex(
                        direction: landscape ? Axis.horizontal : Axis.vertical,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(
                            flex: landscape ? 1 : 6,
                            child: _FitCallSection(child: header),
                          ),
                          Expanded(
                            flex: landscape
                                ? 1
                                : incoming
                                ? 4
                                : voice.canControlAudio &&
                                      MediaQuery.textScalerOf(context)
                                              .scale(13) >
                                          20
                                ? 5
                                : 3,
                            child: _FitCallSection(
                              alignment: landscape
                                  ? Alignment.center
                                  : Alignment.bottomCenter,
                              child: actions,
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

String _endText(String? reason) => switch (reason) {
  'rejected' => 'Call rejected',
  'cancelled' => 'Call cancelled',
  'busy' => 'Line busy',
  'unavailable' => 'Person unavailable',
  'rate_limited' => 'Please try again later',
  'no_answer' => 'No answer',
  'setup_timeout' => 'Call setup timed out',
  'disconnected' || 'server_shutdown' || 'timeout' => 'Connection lost',
  _ => 'Call ended',
};

/// Fits each section inside the display instead of scrolling the call controls.
class _FitCallSection extends StatelessWidget {
  const _FitCallSection({
    required this.child,
    this.alignment = Alignment.topCenter,
  });
  final Widget child;
  final Alignment alignment;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, viewport) => FittedBox(
      fit: BoxFit.scaleDown,
      alignment: alignment,
      child: SizedBox(width: viewport.maxWidth, child: child),
    ),
  );
}

class _CallBackdrop extends StatelessWidget {
  const _CallBackdrop({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: const BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [AppTokens.callTop, AppTokens.callBottom],
      ),
    ),
    child: DecoratedBox(
      decoration: BoxDecoration(
        gradient: RadialGradient(
          center: const Alignment(0, -.85),
          radius: .75,
          colors: [
            AppTokens.callGlow.withValues(alpha: .32),
            AppTokens.callGlow.withValues(alpha: 0),
          ],
        ),
      ),
      child: child,
    ),
  );
}

class _Pill extends StatelessWidget {
  const _Pill({required this.text});
  final String text;
  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: .1),
      borderRadius: BorderRadius.circular(15),
    ),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(10, 6, 12, 6),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.graphic_eq_rounded,
            size: 16,
            color: Color(0xFF6FD3A8),
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              text,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: Color(0xD9FFFFFF),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _RingedAvatar extends StatelessWidget {
  const _RingedAvatar({required this.name, required this.tint});
  final String name;
  final int tint;
  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: 280,
    child: Stack(
      alignment: Alignment.center,
      children: [
        for (final (size, alpha) in [(280.0, .1), (210.0, .14)])
          Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white.withValues(alpha: alpha)),
            ),
          ),
        PersonAvatar(name, radius: 70, tint: tint),
      ],
    ),
  );
}

class _RoundAction extends StatelessWidget {
  const _RoundAction({
    required this.controlKey,
    required this.label,
    required this.icon,
    required this.color,
    required this.onPressed,
  });
  final Key controlKey;
  final String label;
  final IconData icon;
  final Color color;
  final VoidCallback? onPressed;
  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      IconButton.filled(
        key: controlKey,
        tooltip: label,
        onPressed: onPressed,
        style: IconButton.styleFrom(
          backgroundColor: color,
          foregroundColor: Colors.white,
          disabledBackgroundColor: color.withValues(alpha: .4),
          fixedSize: const Size(72, 72),
        ),
        icon: Icon(icon, size: 22),
      ),
      const SizedBox(height: 8),
      Text(
        label,
        style: const TextStyle(fontSize: 13, color: Color(0xD9FFFFFF)),
      ),
    ],
  );
}

class _CallButton extends StatelessWidget {
  const _CallButton({
    required this.controlKey,
    required this.label,
    required this.icon,
    required this.onPressed,
    this.tooltip,
    this.active = false,
  });
  final Key controlKey;
  final String label;
  final String? tooltip;
  final IconData icon;
  final VoidCallback? onPressed;
  final bool active;
  @override
  Widget build(BuildContext context) {
    final background = active
        ? Colors.white
        : Colors.white.withValues(alpha: .14);
    final foreground = active ? AppTokens.callBottom : Colors.white;
    return SizedBox(
      width: 88,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton.filled(
            key: controlKey,
            tooltip: tooltip ?? label,
            isSelected: active,
            onPressed: onPressed,
            style: IconButton.styleFrom(
              backgroundColor: background,
              foregroundColor: foreground,
              // Native confirmation briefly disables both controls. Preserve
              // their confirmed appearance during that wait to avoid flashing.
              disabledBackgroundColor: background,
              disabledForegroundColor: foreground,
              fixedSize: const Size(76, 76),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(26),
              ),
            ),
            icon: Icon(icon, size: 28),
          ),
          const SizedBox(height: 10),
          Text(
            label,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 13, color: Color(0xD9FFFFFF)),
          ),
        ],
      ),
    );
  }
}

String formatCallDuration(Duration value) {
  final seconds = value.inSeconds;
  final minutes = (seconds ~/ 60).toString().padLeft(2, '0');
  return '$minutes:${(seconds % 60).toString().padLeft(2, '0')}';
}
