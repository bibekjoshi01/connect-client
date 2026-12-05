import 'package:flutter/services.dart';

/// Presentation only. Account, contact and API models keep the ten raw digits.
String formatCidn(String digits) {
  if (!RegExp(r'^[0-9]{0,10}$').hasMatch(digits)) return digits;
  return [
    if (digits.isNotEmpty) digits.substring(0, digits.length.clamp(0, 3)),
    if (digits.length > 3) digits.substring(3, digits.length.clamp(3, 6)),
    if (digits.length > 6) digits.substring(6),
  ].join('-');
}

String unformatCidn(String value) => value.replaceAll(RegExp(r'[-\s]'), '');

/// Groups numeric entry while retaining cursor position and natural deletion.
class CidnInputFormatter extends TextInputFormatter {
  const CidnInputFormatter();

  int _digitsBefore(String text, int offset) => text
      .substring(0, offset.clamp(0, text.length))
      .replaceAll(RegExp(r'[^0-9]'), '')
      .length;

  int _offset(int digits) =>
      digits + (digits > 3 ? 1 : 0) + (digits > 6 ? 1 : 0);

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    if (oldValue.text == newValue.text || !newValue.composing.isCollapsed) {
      return newValue;
    }
    var digits = newValue.text.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.length > 10) return oldValue;
    var base = _digitsBefore(newValue.text, newValue.selection.baseOffset);
    var extent = _digitsBefore(newValue.text, newValue.selection.extentOffset);
    // Deleting a dash also deletes the adjacent digit rather than trapping
    // Backspace/Delete at a separator that would immediately be reinserted.
    if (oldValue.selection.isCollapsed &&
        newValue.selection.isCollapsed &&
        oldValue.text.length == newValue.text.length + 1 &&
        digits == oldValue.text.replaceAll(RegExp(r'[^0-9]'), '')) {
      final backspace =
          oldValue.selection.baseOffset > newValue.selection.baseOffset;
      final index = backspace ? base - 1 : base;
      if (index >= 0 && index < digits.length) {
        digits = digits.replaceRange(index, index + 1, '');
        base = extent = backspace ? base - 1 : base;
      }
    }
    final text = formatCidn(digits);
    return TextEditingValue(
      text: text,
      selection: newValue.selection.isValid
          ? TextSelection(
              baseOffset: _offset(base.clamp(0, digits.length)),
              extentOffset: _offset(extent.clamp(0, digits.length)),
              affinity: newValue.selection.affinity,
              isDirectional: newValue.selection.isDirectional,
            )
          : TextSelection.collapsed(offset: text.length),
    );
  }
}
