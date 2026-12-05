import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../ui/app_theme.dart';
import '../auth/auth_models.dart';
import '../ui/cidn_format.dart';

class NewCallScreen extends StatefulWidget {
  const NewCallScreen({
    super.key,
    this.embedded = false,
    required this.onDial,
    this.onSaveContact,
  });
  final ValueChanged<String> onDial;
  final ValueChanged<String>? onSaveContact;
  final bool embedded;

  @override
  State<NewCallScreen> createState() => _NewCallScreenState();
}

class _NewCallScreenState extends State<NewCallScreen> {
  String _callId = '';
  String? _error;

  void _append(String character) {
    if (_callId.length == 10) return;
    setState(() {
      _callId += character;
      _error = null;
    });
  }

  void _delete() => setState(() {
    if (_callId.isNotEmpty) {
      _callId = _callId.substring(0, _callId.length - 1);
    }
    _error = null;
  });

  void _clear() => setState(() {
    _callId = '';
    _error = null;
  });

  Future<void> _paste() async {
    try {
      final clipboard = await Clipboard.getData(Clipboard.kTextPlain);
      if (!mounted) return;
      final value = unformatCidn(clipboard?.text?.trim() ?? '');
      final error = cidnError(value);
      setState(() {
        if (error == null) {
          _callId = value;
          _error = null;
        } else {
          _error = error;
        }
      });
    } on PlatformException {
      if (mounted) {
        setState(
          () => _error = 'Unable to paste. Use the keypad to enter a CIDN.',
        );
      }
    }
  }

  void _dial() {
    final cidn = unformatCidn(_callId);
    final error = cidnError(cidn);
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    widget.onDial(cidn);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final body = SafeArea(
      child: LayoutBuilder(
        builder: (context, viewport) => SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: math.max(0, viewport.maxHeight - 40),
            ),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 330),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const SizedBox(height: 8),
                    ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 80),
                      child: Center(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            _callId.isEmpty ? 'CIDN' : formatCidn(_callId),
                            key: const ValueKey('call-id-display'),
                            textAlign: TextAlign.center,
                            maxLines: 1,
                            softWrap: false,
                            style: theme.textTheme.headlineMedium?.copyWith(
                              fontSize: _callId.isEmpty ? 28 : 40,
                              fontWeight: FontWeight.w500,
                              letterSpacing: .2,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                              color: _callId.isEmpty
                                  ? colors.onSurfaceVariant
                                  : colors.onSurface,
                            ),
                          ),
                        ),
                      ),
                    ),
                    Text(
                      '${_callId.length}/10',
                      key: const ValueKey('call-id-count'),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    if (widget.onSaveContact != null &&
                        cidnError(_callId) == null)
                      TextButton.icon(
                        key: const ValueKey('save-dialed-contact'),
                        onPressed: () => widget.onSaveContact!(_callId),
                        icon: const Icon(
                          CupertinoIcons.person_badge_plus,
                          size: 18,
                        ),
                        label: const Text('Add Contact'),
                      ),
                    if (_error != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Semantics(
                          liveRegion: true,
                          child: Text(
                            _error!,
                            key: const ValueKey('call-id-error'),
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: colors.error,
                            ),
                          ),
                        ),
                      ),
                    const SizedBox(height: 16),
                    for (final row in ['123', '456', '789'])
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: [
                          for (final digit in row.split(''))
                            Expanded(
                              child: _DialKey(
                                key: ValueKey('dial-$digit'),
                                label: digit,
                                onPressed: () => _append(digit),
                              ),
                            ),
                        ],
                      ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        Expanded(
                          child: _DialKey(
                            key: const ValueKey('paste-call-id'),
                            icon: CupertinoIcons.doc_on_clipboard,
                            tooltip: 'Paste CIDN',
                            onPressed: _paste,
                            plain: true,
                          ),
                        ),
                        Expanded(
                          child: _DialKey(
                            key: const ValueKey('dial-0'),
                            label: '0',
                            onPressed: () => _append('0'),
                          ),
                        ),
                        Expanded(
                          child: _DialKey(
                            key: const ValueKey('delete-call-id'),
                            icon: CupertinoIcons.delete_left,
                            tooltip: 'Delete last character. Hold to clear.',
                            onPressed: _callId.isEmpty ? null : _delete,
                            onLongPress: _callId.isEmpty ? null : _clear,
                            plain: true,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    IconButton.filled(
                      key: const ValueKey('start-call'),
                      tooltip: 'Call',
                      onPressed: _dial,
                      style: IconButton.styleFrom(
                        backgroundColor: AppTheme.callColor,
                        foregroundColor: Colors.white,
                        fixedSize: const Size(76, 76),
                        shape: const CircleBorder(),
                      ),
                      icon: const Icon(CupertinoIcons.phone_fill),
                      iconSize: 32,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return widget.embedded
        ? body
        : Scaffold(
            backgroundColor: colors.surface,
            appBar: AppBar(title: const Text('New Call')),
            body: body,
          );
  }
}

class _DialKey extends StatelessWidget {
  const _DialKey({
    super.key,
    this.label,
    this.icon,
    this.tooltip,
    required this.onPressed,
    this.onLongPress,
    this.plain = false,
  });
  final String? label;
  final IconData? icon;
  final String? tooltip;
  final VoidCallback? onPressed;
  final VoidCallback? onLongPress;
  final bool plain;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.all(7),
      child: Center(
        child: TextButton(
          onPressed: onPressed,
          onLongPress: onLongPress,
          style: TextButton.styleFrom(
            foregroundColor: colors.onSurface,
            disabledForegroundColor: colors.onSurfaceVariant.withValues(
              alpha: .4,
            ),
            backgroundColor: plain
                ? Colors.transparent
                : colors.surfaceContainerHigh,
            minimumSize: const Size(76, 76),
            overlayColor: colors.onSurface.withValues(alpha: .08),
            padding: const EdgeInsets.all(12),
            shape: const CircleBorder(),
          ),
          child: icon != null
              ? Tooltip(
                  message: tooltip!,
                  triggerMode: TooltipTriggerMode.manual,
                  child: Icon(icon, size: 26),
                )
              : Text(
                  label!,
                  textScaler: TextScaler.noScaling,
                  style: const TextStyle(
                    fontSize: 36,
                    fontWeight: FontWeight.w400,
                    height: 1.25,
                    letterSpacing: -.8,
                  ),
                ),
        ),
      ),
    );
  }
}
