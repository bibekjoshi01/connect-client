import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../auth/auth_models.dart';
import '../contacts/contacts.dart';
import '../calling/ui_sounds.dart';
import '../ui/cidn_format.dart';
import '../ui/components.dart';
import 'contact_picker_screen.dart';

class NewCallScreen extends StatefulWidget {
  const NewCallScreen({
    super.key,
    this.embedded = false,
    this.connecting = false,
    required this.onDial,
    this.onSaveContact,
    this.contacts,
  });
  final ValueChanged<String> onDial;
  final ContactsController? contacts;
  final ValueChanged<String>? onSaveContact;
  final bool embedded;
  final bool connecting;

  @override
  State<NewCallScreen> createState() => _NewCallScreenState();
}

class _NewCallScreenState extends State<NewCallScreen> {
  String _callId = '';
  String? _error;

  void _append(String character) {
    if (_callId.length == 10) return;
    unawaited(UiSounds.digit(character));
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

  Future<void> _chooseContact() async {
    final contacts = widget.contacts;
    if (contacts == null) return;
    final cidn = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => ContactPickerScreen(contacts: contacts),
      ),
    );
    if (!mounted || widget.contacts != contacts || cidn == null) return;
    setState(() {
      _callId = cidn;
      _error = null;
    });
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

  Widget? _chip(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    if (cidnError(_callId) != null) return null;
    final name = widget.contacts?.nameFor(_callId);
    if (name == null && widget.onSaveContact == null) {
      return null;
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

  Widget _identity(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final chip = _chip(context);
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: SizedBox(
        width: 302,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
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
                        _callId.isEmpty ? 'Enter CIDN' : formatCidn(_callId),
                        key: const ValueKey('call-id-display'),
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        softWrap: false,
                        style: theme.textTheme.displaySmall?.copyWith(
                          fontSize: _callId.isEmpty ? 28 : 40,
                          fontFeatures: const [FontFeature.tabularFigures()],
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
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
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
            if (_error == null && chip != null)
              Padding(padding: const EdgeInsets.only(top: 4), child: chip),
          ],
        ),
      ),
    );
  }

  Widget _keys() => FittedBox(
    fit: BoxFit.scaleDown,
    child: SizedBox(
      width: 290,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final row in ['123', '456', '789'])
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  for (final character in row.split(''))
                    _DialKey(
                      key: ValueKey('dial-$character'),
                      label: character,
                      onPressed: () => _append(character),
                    ),
                ],
              ),
            ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              _DialKey(
                key: const ValueKey('paste-cidn'),
                label: 'Paste CIDN',
                icon: Icons.content_paste_rounded,
                onPressed: _paste,
              ),
              _DialKey(
                key: const ValueKey('dial-0'),
                label: '0',
                onPressed: () => _append('0'),
              ),
              _DialKey(
                key: const ValueKey('choose-contact'),
                label: 'Choose Contact',
                icon: Icons.person_search_outlined,
                onPressed: widget.contacts == null ? null : _chooseContact,
              ),
            ],
          ),
        ],
      ),
    ),
  );

  Widget _callControls(BuildContext context, double height) {
    final colors = Theme.of(context).colorScheme;
    return SizedBox(
      height: height,
      child: Row(
        children: [
          const Expanded(child: SizedBox()),
          IconButton.filled(
            key: const ValueKey('start-call'),
            tooltip: widget.connecting ? 'Connecting Calls' : 'Call',
            onPressed: widget.connecting ? null : _dial,
            style: IconButton.styleFrom(
              backgroundColor: colors.tertiary,
              foregroundColor: Colors.white,
              fixedSize: Size(108, height),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(34),
              ),
            ),
            icon: widget.connecting
                ? SizedBox.square(
                    dimension: 26,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.5,
                      color: colors.onSurfaceVariant,
                      semanticsLabel: 'Connecting calls',
                    ),
                  )
                : const Icon(Icons.call_outlined),
            iconSize: 30,
          ),
          Expanded(
            child: Center(
              child: _callId.isEmpty
                  ? null
                  : Semantics(
                      button: true,
                      label: 'Delete last digit. Hold to clear.',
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
    );
  }

  Widget _layout(BuildContext context) => LayoutBuilder(
    builder: (context, viewport) {
      final landscape =
          viewport.maxWidth >= 520 && viewport.maxWidth > viewport.maxHeight;
      final callHeight = viewport.maxHeight < 500 ? 56.0 : 68.0;
      return Padding(
        padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: landscape ? 720 : 302),
            child: landscape
                ? Row(
                    children: [
                      Expanded(
                        child: Column(
                          children: [
                            Expanded(child: _identity(context)),
                            const SizedBox(height: 12),
                            _callControls(context, callHeight),
                          ],
                        ),
                      ),
                      const SizedBox(width: 32),
                      Expanded(child: _keys()),
                    ],
                  )
                : Column(
                    children: [
                      Expanded(
                        child: Align(
                          alignment: Alignment.bottomCenter,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: SizedBox(
                              width: 302,
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  _identity(context),
                                  const SizedBox(height: 24),
                                  _keys(),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 24),
                      _callControls(context, callHeight),
                    ],
                  ),
          ),
        ),
      );
    },
  );

  @override
  Widget build(BuildContext context) {
    final screen = widget.contacts == null
        ? _layout(context)
        : ListenableBuilder(
            listenable: widget.contacts!,
            builder: (context, _) => _layout(context),
          );
    return widget.embedded
        ? screen
        : Scaffold(
            appBar: AppBar(title: const Text('New Call')),
            body: SafeArea(child: screen),
          );
  }
}

class _DialKey extends StatelessWidget {
  const _DialKey({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
  });
  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final button = TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        enableFeedback: false,
        foregroundColor: colors.onSurface,
        backgroundColor: colors.brightness == Brightness.light
            ? colors.surfaceContainerHighest
            : colors.surfaceContainerHigh,
        fixedSize: const Size(78, 78),
        minimumSize: const Size(78, 78),
        overlayColor: colors.onSurface.withValues(alpha: .08),
        padding: EdgeInsets.zero,
        shape: const CircleBorder(),
      ),
      child: Center(
        child: icon == null
            ? Text(
                label,
                textScaler: TextScaler.noScaling,
                style: const TextStyle(
                  fontSize: 32,
                  fontWeight: FontWeight.w300,
                  height: 1,
                ),
              )
            : Icon(icon, size: 26, semanticLabel: label),
      ),
    );
    return icon == null
        ? button
        : Tooltip(message: label, excludeFromSemantics: true, child: button);
  }
}
