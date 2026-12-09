import 'package:connect_mobile/calling/verification_emojis.dart';
import 'package:connect_mobile/ui/verification_emojis.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('versioned byte alphabet is complete, distinct and deterministic', () {
    expect(verificationAlphabet, hasLength(256));
    expect(
      verificationAlphabet.map((entry) => entry.$1).toSet(),
      hasLength(256),
    );
    expect(
      verificationAlphabet.map((entry) => entry.$2).toSet(),
      hasLength(256),
    );
    final values = verificationEmojis('00010203040506070809feff');
    expect(values, hasLength(12));
    expect(values.first, ('🐶', 'Dog'));
    expect(values.last, ('🧹', 'Broom'));
    expect(values[10], ('🧶', 'Yarn'));
    expect(verificationEmojis('00010203040506070809feff'), values);
    for (final invalid in ['', 'a' * 23, 'g' * 24, 'A' * 24, 'a' * 64]) {
      expect(() => verificationEmojis(invalid), throwsFormatException);
    }
    expect(deviceComparison('abcd' * 16), 'abcd' * 6);
    expect(() => deviceComparison('abcd'), throwsFormatException);
  });

  for (final scale in [1.0, 2.0, 3.0]) {
    testWidgets('emoji labels stay readable on a small screen at ${scale}x', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(scale)),
            child: const Scaffold(
              body: SingleChildScrollView(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: VerificationEmojis(code: '00010203040506070809feff'),
                ),
              ),
            ),
          ),
        ),
      );
      expect(find.text('1. Dog'), findsOneWidget);
      expect(find.text('12. Broom'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
