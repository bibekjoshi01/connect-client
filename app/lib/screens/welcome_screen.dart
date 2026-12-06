import 'package:flutter/material.dart';

import '../ui/components.dart';

class WelcomeScreen extends StatelessWidget {
  const WelcomeScreen({
    super.key,
    required this.onStart,
    required this.onLogin,
    required this.onRecover,
  });
  final VoidCallback onStart;
  final VoidCallback onLogin;
  final VoidCallback onRecover;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, viewport) => SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: (viewport.maxHeight - 40).clamp(0, double.infinity),
              ),
              child: IntrinsicHeight(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Spacer(),
                    SizedBox(
                      height: 320,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          for (final (size, alpha) in [
                            (320.0, .10),
                            (250.0, .16),
                            (180.0, .24),
                          ])
                            Container(
                              width: size,
                              height: size,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: colors.primary.withValues(
                                    alpha: alpha,
                                  ),
                                ),
                              ),
                            ),
                          const BrandMark(size: 100),
                        ],
                      ),
                    ),
                    const SizedBox(height: 30),
                    Text(
                      'Calls,\nbeautifully simple.',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.headlineLarge?.copyWith(
                        height: 1.2,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 14),
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 16),
                      child: SupportingText(
                        'Your CIDN, your people and clear calls — all in one quiet place.',
                        center: true,
                      ),
                    ),
                    const SizedBox(height: 36),
                    const Spacer(),
                    FilledButton(
                      key: const ValueKey('get-started'),
                      onPressed: onStart,
                      child: const Text('Create account'),
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton(
                      key: const ValueKey('open-login'),
                      onPressed: onLogin,
                      style: OutlinedButton.styleFrom(
                        side: BorderSide(color: colors.outlineVariant),
                      ),
                      child: const Text('I already have an account'),
                    ),
                    const SizedBox(height: 4),
                    TextButton(
                      onPressed: onRecover,
                      style: TextButton.styleFrom(
                        foregroundColor: colors.onSurfaceVariant,
                        textStyle: theme.textTheme.bodySmall,
                      ),
                      child: const Text('Forgot CIDN or password?'),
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
