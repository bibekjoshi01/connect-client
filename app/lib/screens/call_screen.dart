import 'dart:async';

import 'package:flutter/material.dart';

import '../calling/call_controller.dart';
import '../calling/voice_controller.dart';
import '../calling/signaling_models.dart';
import '../contacts/contacts.dart';
import '../ui/app_theme.dart';
import '../ui/cidn_format.dart';
import '../ui/components.dart';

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
                voice.status == VoiceStatus.reconnecting || calls.recovering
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
      final note =
          voice.message ??
          (done
              ? 'Call finished'
              : 'Voice call · encrypted to the relay server');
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
                  builder: (context, viewport) => SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        minWidth: (viewport.maxWidth - 48).clamp(
                          0,
                          double.infinity,
                        ),
                        minHeight: (viewport.maxHeight - 44).clamp(
                          0,
                          double.infinity,
                        ),
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Column(
                            children: [
                              _Pill(text: note),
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
                                    fontFeatures: [
                                      FontFeature.tabularFigures(),
                                    ],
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
                          ),
                          if (done)
                            Padding(
                              padding: const EdgeInsets.only(top: 40),
                              child: SizedBox(
                                width: double.infinity,
                                child: FilledButton(
                                  key: const ValueKey('close-call'),
                                  onPressed: () => Navigator.of(context).pop(),
                                  child: const Text('Done'),
                                ),
                              ),
                            )
                          else if (incoming)
                            Padding(
                              padding: const EdgeInsets.only(top: 28),
                              child: Column(
                                children: [
                                  Row(
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      Expanded(
                                        child: Padding(
                                          padding: const EdgeInsets.only(
                                            bottom: 18,
                                          ),
                                          child: _RoundAction(
                                            controlKey: const ValueKey(
                                              'end-call',
                                            ),
                                            label: 'Decline',
                                            icon: Icons.call_end_rounded,
                                            color: AppTheme.endColor,
                                            onPressed:
                                                calls.ending || calls.busy
                                                ? null
                                                : calls.end,
                                          ),
                                        ),
                                      ),
                                      _AnswerTrack(
                                        onAccept:
                                            calls.busy ||
                                                voice.permissionPending
                                            ? null
                                            : () => unawaited(voice.accept()),
                                      ),
                                      const Expanded(child: SizedBox()),
                                    ],
                                  ),
                                  const SizedBox(height: 18),
                                  const Text(
                                    'Swipe up to answer',
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: white70,
                                    ),
                                  ),
                                ],
                              ),
                            )
                          else
                            Padding(
                              padding: const EdgeInsets.only(top: 40),
                              child: Column(
                                children: [
                                  if (voice.status == VoiceStatus.active)
                                    Padding(
                                      padding: const EdgeInsets.only(
                                        bottom: 40,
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
                                            label: voice.systemMuted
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
                                            label: voice.speaker
                                                ? 'Speaker on'
                                                : 'Speaker',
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
                      ),
                    ),
                  ),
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

/// Swipe-up (or tap) answer track from the Figma incoming-call screen.
class _AnswerTrack extends StatefulWidget {
  const _AnswerTrack({required this.onAccept});
  final VoidCallback? onAccept;
  @override
  State<_AnswerTrack> createState() => _AnswerTrackState();
}

class _AnswerTrackState extends State<_AnswerTrack> {
  static const _travel = 150.0;
  double _offset = 0;

  void _end() {
    final accept = _offset <= -_travel * .6;
    setState(() => _offset = 0);
    if (accept) widget.onAccept?.call();
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onAccept != null;
    return Container(
      width: 100,
      height: 250,
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: .08),
        borderRadius: BorderRadius.circular(50),
      ),
      child: Stack(
        alignment: Alignment.topCenter,
        children: [
          for (final (i, top) in [(0, 46.0), (1, 84.0), (2, 122.0)])
            Positioned(
              top: top,
              child: Icon(
                Icons.keyboard_arrow_up_rounded,
                size: 24,
                color: Colors.white.withValues(alpha: .3 + i * .3),
              ),
            ),
          AnimatedPositioned(
            duration: _offset == 0
                ? const Duration(milliseconds: 180)
                : Duration.zero,
            top: 160 + _offset,
            child: GestureDetector(
              onVerticalDragUpdate: enabled
                  ? (d) => setState(
                      () => _offset = (_offset + d.delta.dy).clamp(-_travel, 0),
                    )
                  : null,
              onVerticalDragEnd: enabled ? (_) => _end() : null,
              child: IconButton.filled(
                key: const ValueKey('accept-call'),
                tooltip: 'Accept',
                onPressed: widget.onAccept,
                style: IconButton.styleFrom(
                  backgroundColor: AppTheme.callColor,
                  foregroundColor: Colors.white,
                  disabledBackgroundColor: AppTheme.callColor.withValues(
                    alpha: .4,
                  ),
                  fixedSize: const Size(80, 80),
                ),
                icon: const Icon(Icons.call_outlined, size: 32),
              ),
            ),
          ),
        ],
      ),
    );
  }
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
          fixedSize: const Size(56, 56),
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
    this.active = false,
  });
  final Key controlKey;
  final String label;
  final IconData icon;
  final VoidCallback? onPressed;
  final bool active;
  @override
  Widget build(BuildContext context) {
    final background = active
        ? Colors.white
        : Colors.white.withValues(alpha: .14);
    return SizedBox(
      width: 88,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton.filled(
            key: controlKey,
            tooltip: label,
            onPressed: onPressed,
            style: IconButton.styleFrom(
              backgroundColor: background,
              foregroundColor: active ? AppTokens.callBottom : Colors.white,
              disabledBackgroundColor: background.withValues(
                alpha: background.a * .4,
              ),
              disabledForegroundColor: Colors.white54,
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
