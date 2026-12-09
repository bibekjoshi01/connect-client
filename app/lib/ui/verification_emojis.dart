import 'package:flutter/material.dart';

import '../calling/verification_emojis.dart';

class VerificationEmojis extends StatelessWidget {
  const VerificationEmojis({super.key, required this.code});
  final String code;

  @override
  Widget build(BuildContext context) {
    final emojis = verificationEmojis(code);
    return Table(
      children: [
        for (var row = 0; row < 3; row++)
          TableRow(
            children: [
              for (var i = row * 4; i < row * 4 + 4; i++)
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
                  child: Semantics(
                    label: '${i + 1}. ${emojis[i].$2}',
                    excludeSemantics: true,
                    child: Column(
                      children: [
                        Text(
                          emojis[i].$1,
                          style: const TextStyle(fontSize: 28),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '${i + 1}. ${emojis[i].$2}',
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.labelSmall,
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
      ],
    );
  }
}
