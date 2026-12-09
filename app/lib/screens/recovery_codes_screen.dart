import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../auth/auth_models.dart';
import '../ui/components.dart';
import '../ui/cidn_format.dart';

class RecoveryCodesScreen extends StatefulWidget {
  const RecoveryCodesScreen({
    super.key,
    required this.bundle,
    required this.onDone,
  });
  final RecoveryBundle bundle;
  final VoidCallback onDone;
  @override
  State<RecoveryCodesScreen> createState() => _RecoveryCodesScreenState();
}

class _RecoveryCodesScreenState extends State<RecoveryCodesScreen> {
  bool _saved = false;
  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    child: Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: const Text('Save Recovery Codes'),
      ),
      body: SafeArea(
        child: PageContent(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
          children: [
            const SupportingText(
              'Keep these codes somewhere safe. They can recover both your CIDN and password. Anyone with a code can take over your account. They cannot be shown again.',
            ),
            const SizedBox(height: 14),
            const SectionLabel('Your Permanent CIDN'),
            SelectableText(
              formatCidn(widget.bundle.cidn),
              key: const ValueKey('assigned-cidn'),
              style: Theme.of(context).textTheme.headlineMedium,
            ),
            const SectionLabel('Your 10 Recovery Codes'),
            SurfaceCard(
              child: SelectableText(
                widget.bundle.codes.join('\n'),
                key: const ValueKey('recovery-codes'),
                style: const TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 13,
                  height: 2,
                ),
              ),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              icon: const Icon(Icons.copy),
              label: const Text('Copy CIDN and codes'),
              onPressed: () async {
                try {
                  // The Android host marks this clipboard entry as sensitive.
                  await const MethodChannel(
                    'connect/privacy',
                  ).invokeMethod<void>(
                    'copyRecoveryCodes',
                    'Connect CIDN: ${formatCidn(widget.bundle.cidn)}\nRecovery codes:\n${widget.bundle.codes.join('\n')}',
                  );
                  if (context.mounted) {
                    showFeedback(
                      context,
                      'Copied. Save privately, then clear your clipboard.',
                    );
                  }
                } on PlatformException {
                  if (context.mounted) {
                    showFeedback(
                      context,
                      'Could not copy. Select and save the codes instead.',
                    );
                  }
                } on MissingPluginException {
                  if (context.mounted) {
                    showFeedback(context, 'Select and save the codes instead.');
                  }
                }
              },
            ),
            CheckboxListTile(
              key: const ValueKey('saved-codes'),
              contentPadding: EdgeInsets.zero,
              title: const Text(
                'I have saved my CIDN and recovery codes privately.',
              ),
              value: _saved,
              onChanged: (value) {
                // Copy feedback must not cover Continue after acknowledgement.
                ScaffoldMessenger.of(context).hideCurrentSnackBar();
                setState(() => _saved = value ?? false);
              },
            ),
            const SizedBox(height: 12),
            FilledButton(
              key: const ValueKey('continue-after-codes'),
              onPressed: _saved ? widget.onDone : null,
              child: const Text('Continue'),
            ),
          ],
        ),
      ),
    ),
  );
}
