class AccountProfile {
  const AccountProfile({
    required this.accountId,
    required this.username,
    required this.cidn,
  });
  final String accountId;
  final String username;
  final String cidn;

  factory AccountProfile.fromJson(Map<String, dynamic> json) {
    final profile = AccountProfile(
      accountId: json['account_id'] as String,
      username: json['username'] as String,
      cidn: json['cidn'] as String,
    );
    if (!RegExp(r'^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$')
            .hasMatch(profile.accountId) ||
        usernameError(profile.username) != null ||
        cidnError(profile.cidn) != null) {
      throw const FormatException('Invalid profile');
    }
    return profile;
  }

  Map<String, dynamic> toJson() => {
    'account_id': accountId,
    'username': username,
    'cidn': cidn,
  };
}

class AccountSession {
  const AccountSession({
    required this.token,
    required this.expiresAt,
    required this.profile,
  });
  final String token;
  final DateTime expiresAt;
  final AccountProfile profile;

  factory AccountSession.fromJson(Map<String, dynamic> json) {
    final session = AccountSession(
      token: json['token'] as String,
      expiresAt: DateTime.parse(json['expires_at'] as String).toUtc(),
      profile: AccountProfile.fromJson(json['profile'] as Map<String, dynamic>),
    );
    if (!RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(session.token)) {
      throw const FormatException('Invalid session');
    }
    return session;
  }

  AccountSession withProfile(AccountProfile value) =>
      AccountSession(token: token, expiresAt: expiresAt, profile: value);

  Map<String, dynamic> toJson() => {
    'token': token,
    'expires_at': expiresAt.toUtc().toIso8601String(),
    'profile': profile.toJson(),
  };
}

class RecoveryBundle {
  RecoveryBundle({required this.cidn, required List<String> codes})
    : codes = List.unmodifiable(codes) {
    if (cidnError(cidn) != null ||
        codes.length != 10 ||
        codes.toSet().length != 10 ||
        codes.any(
          (c) => !RegExp(r'^[a-f0-9]{8}(-[a-f0-9]{8}){3}$').hasMatch(c),
        )) {
      throw const FormatException('Invalid recovery codes');
    }
  }
  final String cidn;
  final List<String> codes;
}

String? usernameError(String? value) =>
    RegExp(r'^[A-Za-z][A-Za-z0-9_]{2,31}$').hasMatch(value ?? '')
    ? null
    : 'Use 3–32 letters, numbers or underscores, starting with a letter.';

String? cidnError(String? value) {
  if (value == null || !RegExp(r'^[0-9]{10}$').hasMatch(value)) {
    return 'Enter a 10-digit CIDN.';
  }
  if (value.split('').toSet().length == 1) {
    return 'This CIDN is reserved because all ten digits are the same.';
  }
  return null;
}

String? newPasswordError(String? value) =>
    value != null && value.runes.length >= 15 && value.runes.length <= 128
    ? null
    : 'Use 15–128 characters. Choose an uncommon password or passphrase.';

String? currentPasswordError(String? value) =>
    value != null && value.isNotEmpty && value.runes.length <= 128
    ? null
    : 'Enter your password (up to 128 characters).';

String? recoveryCodeError(String? value) =>
    RegExp(r'^([A-Fa-f0-9]{32}|[A-Fa-f0-9]{8}(-[A-Fa-f0-9]{8}){3})$')
        .hasMatch(value?.trim() ?? '')
    ? null
    : 'Enter a complete recovery code.';
