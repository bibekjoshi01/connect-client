import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../calling/call_controller.dart';
import '../calling/voice_controller.dart';
import '../calling/signaling_models.dart';
import '../contacts/contacts.dart';
import '../ui/app_theme.dart';
import '../ui/cidn_format.dart';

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
              CallPhase.inviting => 'Contacting…',
              CallPhase.ringing => incoming ? 'Incoming call' : 'Calling…',
              CallPhase.accepted || CallPhase.connected =>
                voice.status == VoiceStatus.reconnecting || calls.recovering
                    ? 'Reconnecting…'
                    : voice.status == VoiceStatus.active
                    ? 'Connected · ${formatCallDuration(voice.elapsed)}'
                    : 'Connecting audio…',
              _ => _endText(call?.reason),
            };
      return PopScope(
        canPop: done,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) calls.dismiss();
        },
        child: Theme(
          data: AppTheme.dark(),
          child: Scaffold(
            backgroundColor: const Color(0xFF101C29),
            body: SafeArea(
              child: LayoutBuilder(
                builder: (context, viewport) => SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: (viewport.maxHeight - 48).clamp(
                        0,
                        double.infinity,
                      ),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Column(
                          children: [
                            const SizedBox(height: 36),
                            const CircleAvatar(
                              radius: 40,
                              child: Icon(CupertinoIcons.person_fill, size: 36),
                            ),
                            const SizedBox(height: 24),
                            Text(
                              savedName ??
                                  (call?.peerUsername.isNotEmpty == true
                                      ? '@${call!.peerUsername}'
                                      : call == null
                                      ? 'Connect'
                                      : formatCidn(call.peerCidn)),
                              key: const ValueKey('call-peer'),
                              textAlign: TextAlign.center,
                              style: Theme.of(context).textTheme.headlineLarge
                                  ?.copyWith(color: Colors.white),
                            ),
                            if (savedName != null &&
                                call?.peerUsername.isNotEmpty == true) ...[
                              const SizedBox(height: 8),
                              Text(
                                '@${call!.peerUsername}',
                                style: const TextStyle(color: Colors.white70),
                              ),
                            ],
                            if (savedName != null ||
                                call?.peerUsername.isNotEmpty == true) ...[
                              const SizedBox(height: 8),
                              Text(
                                formatCidn(call!.peerCidn),
                                style: const TextStyle(color: Colors.white70),
                              ),
                            ],
                            const SizedBox(height: 20),
                            Text(
                              status,
                              key: const ValueKey('call-status'),
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontSize: 22,
                                color: Colors.white,
                              ),
                            ),
                            const SizedBox(height: 20),
                            Text(
                              voice.message ??
                                  (done
                                      ? 'Call finished'
                                      : 'Voice call · encrypted to the relay server'),
                              textAlign: TextAlign.center,
                              style: TextStyle(color: Colors.white70),
                            ),
                            if (calls.message != null) ...[
                              const SizedBox(height: 16),
                              Text(
                                calls.message!,
                                textAlign: TextAlign.center,
                                style: const TextStyle(color: Colors.white70),
                              ),
                            ],
                          ],
                        ),
                        if (!done && voice.status == VoiceStatus.active)
                          Padding(
                            padding: const EdgeInsets.only(top: 28),
                            child: Wrap(
                              alignment: WrapAlignment.center,
                              spacing: 36,
                              runSpacing: 20,
                              children: [
                                _CallButton(
                                  controlKey: const ValueKey('mute-control'),
                                  label: voice.systemMuted
                                      ? 'Muted by Android'
                                      : voice.muted
                                      ? 'Unmute'
                                      : 'Mute',
                                  icon: voice.muted
                                      ? CupertinoIcons.mic_slash_fill
                                      : CupertinoIcons.mic_fill,
                                  color: voice.muted
                                      ? const Color(0xFF007AFF)
                                      : const Color(0xFF344454),
                                  onPressed:
                                      voice.controlsBusy || voice.systemMuted
                                      ? null
                                      : () => unawaited(voice.toggleMute()),
                                ),
                                _CallButton(
                                  controlKey: const ValueKey('speaker-control'),
                                  label: voice.speaker
                                      ? 'Speaker on'
                                      : 'Speaker',
                                  icon: CupertinoIcons.speaker_2_fill,
                                  color: voice.speaker
                                      ? const Color(0xFF007AFF)
                                      : const Color(0xFF344454),
                                  onPressed: voice.controlsBusy
                                      ? null
                                      : () => unawaited(voice.toggleSpeaker()),
                                ),
                              ],
                            ),
                          ),
                        Padding(
                          padding: const EdgeInsets.only(top: 40, bottom: 24),
                          child: done
                              ? FilledButton(
                                  key: const ValueKey('close-call'),
                                  onPressed: () => Navigator.of(context).pop(),
                                  child: const Text('Done'),
                                )
                              : Wrap(
                                  alignment: WrapAlignment.center,
                                  spacing: 40,
                                  runSpacing: 24,
                                  children: [
                                    _CallButton(
                                      controlKey: const ValueKey('end-call'),
                                      label: incoming
                                          ? 'Reject'
                                          : (call.phase == CallPhase.accepted ||
                                                call.phase ==
                                                    CallPhase.connected)
                                          ? 'End call'
                                          : 'Cancel',
                                      icon: CupertinoIcons.phone_down_fill,
                                      color: const Color(0xFFFF453A),
                                      onPressed:
                                          calls.ending ||
                                              calls.busy &&
                                                  call.phase !=
                                                      CallPhase.inviting
                                          ? null
                                          : calls.end,
                                    ),
                                    if (incoming)
                                      _CallButton(
                                        controlKey: const ValueKey(
                                          'accept-call',
                                        ),
                                        label: 'Accept',
                                        icon: CupertinoIcons.phone_fill,
                                        color: AppTheme.callColor,
                                        onPressed:
                                            calls.busy ||
                                                voice.permissionPending
                                            ? null
                                            : () => unawaited(voice.accept()),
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

class _CallButton extends StatelessWidget {
  const _CallButton({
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
          disabledBackgroundColor: color.withValues(alpha: .35),
          disabledForegroundColor: Colors.white54,
          fixedSize: const Size(72, 72),
          shape: const CircleBorder(),
        ),
        icon: Icon(icon, size: 30),
      ),
      const SizedBox(height: 10),
      Text(label, style: const TextStyle(color: Colors.white)),
    ],
  );
}

String formatCallDuration(Duration value) {
  final seconds = value.inSeconds;
  final minutes = (seconds ~/ 60).toString().padLeft(2, '0');
  return '$minutes:${(seconds % 60).toString().padLeft(2, '0')}';
}
