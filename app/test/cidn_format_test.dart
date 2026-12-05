import 'package:connect_mobile/ui/cidn_format.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

TextEditingValue editing(String text, int offset) => TextEditingValue(
  text: text,
  selection: TextSelection.collapsed(offset: offset),
);

void main() {
  test('CIDNs group progressively and retain leading zeros', () {
    expect(formatCidn(''), '');
    expect(formatCidn('012'), '012');
    expect(formatCidn('0123'), '012-3');
    expect(formatCidn('012345'), '012-345');
    expect(formatCidn('0123456'), '012-345-6');
    expect(formatCidn('0123456789'), '012-345-6789');
    expect(unformatCidn(' 012-345-6789 '), '0123456789');
    expect(unformatCidn('012-345-678x'), '012345678x');
  });

  test(
    'formatted paste, insertion and replacement keep cursor and digit limits',
    () {
      const formatter = CidnInputFormatter();
      final pasted = formatter.formatEditUpdate(
        editing('', 0),
        editing('012-345-6789', 12),
      );
      expect(pasted.text, '012-345-6789');
      expect(pasted.selection.baseOffset, 12);
      final inserted = formatter.formatEditUpdate(
        editing('012', 3),
        editing('0123', 4),
      );
      expect(inserted.text, '012-3');
      expect(inserted.selection.baseOffset, 5);
      expect(
        formatter.formatEditUpdate(pasted, editing('012-345-67890', 13)),
        pasted,
      );
      expect(formatter.formatEditUpdate(pasted, editing('', 0)).text, '');
    },
  );

  test('backspace and forward delete do not get stuck on a separator', () {
    const formatter = CidnInputFormatter();
    final backwards = formatter.formatEditUpdate(
      editing('012-345', 4),
      editing('012345', 3),
    );
    expect(backwards.text, '013-45');
    expect(backwards.selection.baseOffset, 2);
    final forwards = formatter.formatEditUpdate(
      editing('012-345', 3),
      editing('012345', 3),
    );
    expect(forwards.text, '012-45');
    expect(forwards.selection.baseOffset, 3);
  });
}
