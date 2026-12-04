import '../auth/auth_models.dart';

/// CIDNs are stored and shown as ten plain digits, as the server issues them.
final _nonDigits = RegExp(r'[^0-9]');

/// Same rule as account forms: ten digits, not all the same.
bool isValidCidn(String value) => cidnError(value) == null;

/// Strips spaces and separators from typed or pasted text. Returns the
/// digits only when they form a valid CIDN.
String? normalizeCidn(String raw) {
  final digits = raw.replaceAll(_nonDigits, '');
  return isValidCidn(digits) ? digits : null;
}
