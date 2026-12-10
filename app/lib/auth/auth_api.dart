import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'auth_models.dart';

class AuthFailure implements Exception {
  const AuthFailure(this.code, {this.status, this.retryAfter});
  final String code;
  final int? status;
  final int? retryAfter;

  String get message => switch (code) {
    'unauthorized' =>
      'Credentials were not accepted, or your session has expired.',
    'conflict' => 'That username is already taken. Try another.',
    'invalid_request' => 'Check your details. New passwords must be uncommon, 15–128 characters, and must not contain your username or CIDN.',
    'rate_limited' =>
      'Too many attempts. Try again in ${retryAfter ?? 60} seconds.',
    'network' =>
      'Could not reach Connect. Check your connection and try again.',
    'timeout' => 'The request timed out. It may have completed. Check your account before retrying.',
    'busy' => 'Please wait for the current request to finish.',
    'session_expired' => 'Your session expired or was replaced by another login. Please log in again.',
    _ => 'Connect is temporarily unavailable. Please try again.',
  };
  // Never include URLs, bodies, passwords or tokens in errors.
  @override
  String toString() => 'AuthFailure($code)';
}

/// Native mobile transport: verified TLS, no redirects/retries, bounded bodies.
class AuthApi {
  AuthApi({Uri? baseUrl, this.timeout = const Duration(seconds: 15)})
    : baseUrl =
          baseUrl ??
          Uri.parse(
            const String.fromEnvironment(
              'API_BASE_URL',
              defaultValue: 'https://connect.bibekjoshi01.com.np',
            ),
          ) {
    final local = [
      '127.0.0.1',
      'localhost',
      '::1',
      '10.0.2.2',
    ].contains(this.baseUrl.host);
    if (!(this.baseUrl.scheme == 'https' ||
            (kDebugMode && local && this.baseUrl.scheme == 'http')) ||
        this.baseUrl.host.isEmpty ||
        this.baseUrl.userInfo.isNotEmpty ||
        this.baseUrl.hasQuery ||
        this.baseUrl.hasFragment ||
        !['', '/'].contains(this.baseUrl.path)) {
      throw ArgumentError(
        'API_BASE_URL must be an HTTPS origin (debug also allows local HTTP).',
      );
    }
  }
  final Uri baseUrl;
  final Duration timeout;
  String get origin => baseUrl.origin;

  Future<void> submitCallQuality(Map<String, Object?> report) async {
    if (baseUrl.scheme != 'https') return;
    await _request('POST', '/v1/call-quality', body: report, expected: 204);
  }

  Future<Map<String, dynamic>> _request(
    String method,
    String path, {
    Map<String, Object?>? body,
    String? token,
    required int expected,
  }) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      return await (() async {
        final request = await client.openUrl(method, baseUrl.resolve(path));
        request.followRedirects = false;
        request.headers.set(HttpHeaders.acceptHeader, 'application/json');
        if (token != null) {
          request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
        }
        if (body != null) {
          request.headers.contentType = ContentType.json;
          request.add(utf8.encode(jsonEncode(body)));
        }
        final response = await request.close();
        final bytes = <int>[];
        await for (final chunk in response) {
          if (bytes.length + chunk.length > 65536) {
            throw const AuthFailure('unavailable');
          }
          bytes.addAll(chunk);
        }
        if (response.statusCode != expected) {
          final status = response.statusCode;
          final code = switch (status) {
            400 => 'invalid_request',
            401 => 'unauthorized',
            409 => 'conflict',
            429 => 'rate_limited',
            _ => 'unavailable',
          };
          final retry = int.tryParse(
            response.headers.value('retry-after') ?? '',
          );
          throw AuthFailure(
            code,
            status: status,
            retryAfter: retry?.clamp(1, 3600),
          );
        }
        if (expected == 204) return <String, dynamic>{};
        return jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
      })().timeout(timeout);
    } on AuthFailure {
      rethrow;
    } on TimeoutException {
      throw const AuthFailure('timeout');
    } on SocketException {
      throw const AuthFailure('network');
    } on HandshakeException {
      throw const AuthFailure('network');
    } on HttpException {
      throw const AuthFailure('network');
    } catch (_) {
      throw const AuthFailure('unavailable');
    } finally {
      client.close(force: true);
    }
  }

  // Parsing errors are always sanitized at this API boundary.
  Future<T> _parse<T>(
    Future<Map<String, dynamic>> response,
    T Function(Map<String, dynamic>) parse,
  ) async {
    try {
      return parse(await response);
    } on AuthFailure {
      rethrow;
    } catch (_) {
      throw const AuthFailure('unavailable');
    }
  }

  Future<(AccountSession, RecoveryBundle)> register(
    String username,
    String password,
  ) => _parse(
    _request(
      'POST',
      '/v1/accounts',
      body: {'username': username, 'password': password},
      expected: 201,
    ),
    (json) {
      final session = AccountSession.fromJson(json);
      return (
        session,
        RecoveryBundle(
          cidn: session.profile.cidn,
          codes: (json['recovery_codes'] as List).cast<String>(),
        ),
      );
    },
  );
  Future<AccountSession> login(String cidn, String password) => _parse(
    _request(
      'POST',
      '/v1/sessions',
      body: {'cidn': cidn, 'password': password},
      expected: 200,
    ),
    AccountSession.fromJson,
  );
  Future<AccountProfile> profile(String token) => _parse(
    _request('GET', '/v1/me', token: token, expected: 200),
    AccountProfile.fromJson,
  );
  Future<AccountProfile> rename(String token, String username) => _parse(
    _request(
      'PATCH',
      '/v1/me',
      token: token,
      body: {'username': username},
      expected: 200,
    ),
    AccountProfile.fromJson,
  );
  Future<void> logout(String token) async {
    await _request(
      'DELETE',
      '/v1/sessions/current',
      token: token,
      expected: 204,
    );
  }

  Future<void> changePassword(
    String token,
    String current,
    String password,
  ) async {
    await _request(
      'POST',
      '/v1/me/password',
      token: token,
      body: {'current_password': current, 'new_password': password},
      expected: 204,
    );
  }

  Future<RecoveryBundle> rotateCodes(
    String token,
    String cidn,
    String password,
  ) => _parse(
    _request(
      'POST',
      '/v1/me/recovery-codes',
      token: token,
      body: {'current_password': password},
      expected: 200,
    ),
    (json) => RecoveryBundle(
      cidn: cidn,
      codes: (json['recovery_codes'] as List).cast<String>(),
    ),
  );
  Future<RecoveryBundle> recover(String code, String password) => _parse(
    _request(
      'POST',
      '/v1/recovery',
      body: {'recovery_code': code, 'new_password': password},
      expected: 200,
    ),
    (json) => RecoveryBundle(
      cidn: json['cidn'] as String,
      codes: (json['recovery_codes'] as List).cast<String>(),
    ),
  );
  Future<void> registerPush(String token, String address) async {
    await _request(
      'PUT',
      '/v1/me/push-token',
      token: token,
      body: {'token': address},
      expected: 204,
    );
  }
}
