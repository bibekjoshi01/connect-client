import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:connect_mobile/app/connect_app.dart';
import 'package:connect_mobile/auth/auth_api.dart';
import 'package:connect_mobile/auth/auth_controller.dart';
import 'package:connect_mobile/auth/auth_models.dart';
import 'package:connect_mobile/auth/session_store.dart';
import 'package:connect_mobile/calling/call_controller.dart';
import 'package:connect_mobile/calling/signaling_models.dart';
import 'package:connect_mobile/ui/cidn_format.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Finder qaKey(String value) => find.byKey(ValueKey(value));

class QaAuthApi extends AuthApi {
  String? expectedLoginCidn;
  String? expectedLoginPassword;
  @override
  Future<AccountSession> login(String cidn, String password) async {
    if (expectedLoginPassword != null) {
      qaCheck(
        cidn == expectedLoginCidn,
        'Login must submit the displayed recovered CIDN',
      );
      qaCheck(
        password == expectedLoginPassword,
        'Login must submit the entered new password',
      );
      expectedLoginCidn = null;
      expectedLoginPassword = null;
    }
    try {
      return await super.login(cidn, password);
    } on AuthFailure catch (error) {
      debugPrint('[QA] Login response: ${error.code}, status=${error.status}');
      rethrow;
    }
  }
}

// Assertions deliberately report booleans/labels, never credentials or codes.
void qaCheck(bool condition, String label) =>
    expect(condition, isTrue, reason: label);

Future<void> requireQaInstall() async {
  qaCheck(
    const bool.fromEnvironment('QA_LIVE'),
    'Live QA must be explicitly enabled',
  );
  final process = utf8
      .decode(await File('/proc/self/cmdline').readAsBytes())
      .split('\u0000')
      .first;
  qaCheck(
    process == 'dev.connect.connect_mobile.qa',
    'Use the isolated Connect QA package; never the normal app',
  );
}

String qaRandom([int bytes = 16]) {
  final random = Random.secure();
  return List.generate(
    bytes,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

Future<void> qaSettle(WidgetTester tester) => tester.pumpAndSettle(
  const Duration(milliseconds: 100),
  EnginePhase.sendSemanticsUpdate,
  const Duration(seconds: 40),
);

Future<void> qaTap(WidgetTester tester, Finder finder) async {
  await qaSettle(tester);
  qaCheck(finder.evaluate().length == 1, 'Expected one actionable control');
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await qaSettle(tester);
}

Future<void> qaEnter(WidgetTester tester, String field, String value) async {
  final finder = qaKey(field);
  await tester.ensureVisible(finder);
  // On a real IME, opening a previously used field can send its old editing
  // state back asynchronously. Establish that connection before injecting text.
  await tester.showKeyboard(finder);
  await tester.pumpAndSettle(const Duration(milliseconds: 300));
  await tester.enterText(finder, value);
  await tester.pumpAndSettle(const Duration(milliseconds: 300));
  qaCheck(
    tester.widget<TextFormField>(finder).controller?.text ==
        (field == 'cidn-field' || field == 'contact-cidn-field'
            ? formatCidn(unformatCidn(value))
            : value),
    'Android field must retain the intended test input',
  );
}

Future<void> qaPasswords(WidgetTester tester, String value) async {
  await qaEnter(tester, 'new-password-field', value);
  await qaEnter(tester, 'confirm-password-field', value);
}

Future<void> qaBack(WidgetTester tester) async {
  await tester.pageBack();
  await qaSettle(tester);
}

Future<void> qaSaveCodes(WidgetTester tester) async {
  final continueButton = tester.widget<FilledButton>(
    qaKey('continue-after-codes'),
  );
  qaCheck(
    continueButton.onPressed == null,
    'Saving codes must require acknowledgement',
  );
  await qaTap(tester, qaKey('saved-codes'));
  await qaTap(tester, qaKey('continue-after-codes'));
}

Future<AuthController> qaBoot(
  WidgetTester tester,
  SecureSessionStore store, {
  AuthApi? api,
  DateTime Function()? now,
}) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
  final auth = AuthController(api: api ?? AuthApi(), store: store, now: now);
  await tester.pumpWidget(
    ConnectApp(
      auth: auth,
      calls: CallController(
        connect: (_) async => throw const SignalingFailure('unavailable'),
      ),
    ),
  );
  await qaSettle(tester);
  return auth;
}

Future<void> qaStatus(
  Future<Object?> Function() request,
  int expected,
  String label,
) async {
  try {
    await request();
    qaCheck(false, label);
  } on AuthFailure catch (error) {
    qaCheck(error.status == expected, label);
  }
}
