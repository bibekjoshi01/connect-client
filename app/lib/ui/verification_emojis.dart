import 'package:flutter/material.dart';

import '../calling/verification_emojis.dart';

class VerificationEmojis extends StatelessWidget {
  const VerificationEmojis({super.key, required this.code});
  final String code;

  @override
  Widget build(BuildContext context) {
    final emojis = verificationEmojis(code);
    return Semantics(
      container: true,
      label: 'Call emojis: ${emojis.map((emoji) => emoji.$2).join(', ')}',
      excludeSemantics: true,
      child: Wrap(
        alignment: WrapAlignment.center,
        spacing: 14,
        runSpacing: 4,
        textDirection: TextDirection.ltr,
        children: [
          for (final (glyph, _) in emojis)
            Text(glyph, style: const TextStyle(fontSize: 30)),
        ],
      ),
    );
  }
}
