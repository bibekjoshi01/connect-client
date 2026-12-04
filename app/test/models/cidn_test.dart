import 'package:connect_mobile/models/cidn.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('isValidCidn accepts exactly ten digits', () {
    expect(isValidCidn('4826190375'), isTrue);
    for (final bad in [
      '',
      '482619037',
      '48261903755',
      '48261903a5',
      '482 619 0375',
    ]) {
      expect(isValidCidn(bad), isFalse, reason: bad);
    }
  });

  test(
    'isValidCidn rejects repeated-digit numbers and keeps leading zeros',
    () {
      expect(isValidCidn('0123456789'), isTrue);
      expect(isValidCidn('0000000000'), isFalse);
      expect(isValidCidn('7777777777'), isFalse);
    },
  );

  test('normalizeCidn handles real-world paste', () {
    expect(normalizeCidn('482 619 0375\n'), '4826190375');
    expect(normalizeCidn('+482-619-0375'), '4826190375');
    expect(normalizeCidn('482 619 0375'), '4826190375');
    expect(normalizeCidn('48261903755'), isNull);
    expect(normalizeCidn('hello'), isNull);
  });
}
