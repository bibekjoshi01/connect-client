import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../auth/auth_models.dart';
import '../contacts/contacts.dart';
import '../ui/cidn_format.dart';
import '../ui/components.dart';

class NewCallScreen extends StatefulWidget {
  const NewCallScreen({
    super.key,
    this.embedded = false,
    required this.onDial,
    this.onSaveContact,
    this.contacts,
  });
  final ValueChanged<String> onDial;
  final ContactsController? contacts;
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

  Widget _chip(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    if (cidnError(_callId) != null) return const SizedBox.shrink();
    final name = widget.contacts?.nameFor(_callId);
    if (name == null && widget.onSaveContact == null) {
      return const SizedBox.shrink();
    }
    return Material(
      color: colors.surfaceContainerLow,
      shape: const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: name == null ? const ValueKey('save-dialed-contact') : null,
        onTap: name == null ? () => widget.onSaveContact!(_callId) : null,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(5, 5, 14, 5),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (name != null)
                PersonAvatar(name, radius: 14, tint: avatarTint(_callId))
              else
                CircleAvatar(
                  radius: 14,
                  backgroundColor: colors.primaryContainer,
                  foregroundColor: colors.primary,
                  child: const Icon(Icons.add_rounded, size: 18),
                ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  name ?? 'Add contact',
                  key: name == null ? null : const ValueKey('dialed-contact'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall,
                ),
              ),
              if (name != null) ...[
                const SizedBox(width: 8),
                Text(
                  'Contact',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  void _symbol() =>
      setState(() => _error = 'CIDNs use digits only. Enter 10 digits.');

  Widget _keyRow(List<Widget> keys) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: keys,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final body = LayoutBuilder(
      builder: (context, viewport) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: math.max(0, viewport.maxHeight - 40),
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 302),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Column(
                    children: [
                      SizedBox(height: viewport.maxHeight > 640 ? 56 : 12),
                      GestureDetector(
                        key: const ValueKey('paste-call-id'),
                        behavior: HitTestBehavior.opaque,
                        onLongPress: _paste,
                        child: Semantics(
                          hint: 'Long press to paste a CIDN',
                          child: SizedBox(
                            height: 56,
                            width: double.infinity,
                            child: Center(
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  _callId.isEmpty
                                      ? 'Enter CIDN'
                                      : formatCidn(_callId),
                                  key: const ValueKey('call-id-display'),
                                  textAlign: TextAlign.center,
                                  maxLines: 1,
                                  softWrap: false,
                                  style: theme.textTheme.displaySmall?.copyWith(
                                    fontSize: _callId.isEmpty ? 28 : 40,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                    color: _callId.isEmpty
                                        ? colors.outline
                                        : colors.onSurface,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      SizedBox(
                        height: 38,
                        child: Center(child: _chip(context)),
                      ),
                      SizedBox(
                        height: 40,
                        child: _error == null
                            ? null
                            : Center(
                                child: Semantics(
                                  liveRegion: true,
                                  child: Text(
                                    _error!,
                                    key: const ValueKey('call-id-error'),
                                    textAlign: TextAlign.center,
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: colors.error,
                                    ),
                                  ),
                                ),
                              ),
                      ),
                    ],
                  ),
                  Column(
                    children: [
                      for (final row in ['123', '456', '789'])
                        _keyRow([
                          for (final digit in row.split(''))
                            _DialKey(
                              key: ValueKey('dial-$digit'),
                              label: digit,
                              letters: _letters[digit],
                              onPressed: () => _append(digit),
                            ),
                        ]),
                      _keyRow([
                        _DialKey(
                          key: const ValueKey('dial-star'),
                          label: '*',
                          onPressed: _symbol,
                        ),
                        _DialKey(
                          key: const ValueKey('dial-0'),
                          label: '0',
                          letters: '+',
                          onPressed: () => _append('0'),
                        ),
                        _DialKey(
                          key: const ValueKey('dial-hash'),
                          label: '#',
                          onPressed: _symbol,
                        ),
                      ]),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          const Expanded(child: SizedBox()),
                          IconButton.filled(
                            key: const ValueKey('start-call'),
                            tooltip: 'Call',
                            onPressed: _dial,
                            style: IconButton.styleFrom(
                              backgroundColor: colors.tertiary,
                              foregroundColor: Colors.white,
                              fixedSize: const Size(108, 68),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(34),
                              ),
                            ),
                            icon: const Icon(Icons.call_outlined),
                            iconSize: 30,
                          ),
                          Expanded(
                            child: Center(
                              child: _callId.isEmpty
                                  ? null
                                  : Semantics(
                                      button: true,
                                      label:
                                          'Delete last digit. Hold to clear.',
                                      child: InkResponse(
                                        key: const ValueKey('delete-call-id'),
                                        onTap: _delete,
                                        onLongPress: _clear,
                                        radius: 28,
                                        child: Padding(
                                          padding: const EdgeInsets.all(12),
                                          child: Icon(
                                            Icons.backspace_outlined,
                                            size: 26,
                                            color: colors.onSurfaceVariant,
                                          ),
                                        ),
                                      ),
                                    ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    final screen = widget.contacts == null
        ? body
        : ListenableBuilder(
            listenable: widget.contacts!,
            builder: (context, _) => body,
          );
    return widget.embedded
        ? screen
        : Scaffold(
            appBar: AppBar(title: const Text('New Call')),
            body: SafeArea(child: screen),
          );
  }
}

const _letters = {
  '2': 'ABC',
  '3': 'DEF',
  '4': 'GHI',
  '5': 'JKL',
  '6': 'MNO',
  '7': 'PQRS',
  '8': 'TUV',
  '9': 'WXYZ',
};

class _DialKey extends StatelessWidget {
  const _DialKey({
    super.key,
    required this.label,
    this.letters,
    required this.onPressed,
  });
  final String label;
  final String? letters;
  final VoidCallback onPressed;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        foregroundColor: colors.onSurface,
        backgroundColor: colors.surfaceContainerHigh,
        fixedSize: const Size(78, 78),
        minimumSize: const Size(78, 78),
        overlayColor: colors.onSurface.withValues(alpha: .08),
        padding: EdgeInsets.zero,
        shape: const CircleBorder(),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            textScaler: TextScaler.noScaling,
            style: TextStyle(
              fontSize: label == '*' || label == '#' ? 30 : 32,
              fontWeight: FontWeight.w300,
              height: 1.15,
            ),
          ),
          if (letters != null)
            Text(
              letters!,
              textScaler: TextScaler.noScaling,
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w600,
                letterSpacing: 1.6,
                height: 1.2,
                color: colors.onSurfaceVariant,
              ),
            ),
        ],
      ),
    );
  }
}
