import 'package:connect_mobile/app/connect_app.dart';
import 'package:connect_mobile/auth/auth_controller.dart';
import 'package:connect_mobile/recents/recents.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'auth_fakes.dart';
import 'call_fakes.dart';
import 'contact_fakes.dart';

Future<void> tap(WidgetTester tester, Finder finder) async {
  await tester.pumpAndSettle();
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> start(
  WidgetTester tester,
  FakeAuthApi api,
  MemorySessionStore store,
) async {
  final auth = AuthController(api: api, store: store);
  await tester.pumpWidget(
    ConnectApp(
      auth: auth,
      calls: offlineCalls(),
      contactsStore: (_, _) => MemoryContactsStore(),
      recentsStore: (_, _) => MemoryRecentsStore(),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> newPassword(WidgetTester tester, String value) async {
  await tester.enterText(
    find.byKey(const ValueKey('new-password-field')),
    value,
  );
  await tester.enterText(
    find.byKey(const ValueKey('confirm-password-field')),
    value,
  );
}

Future<void> saveCodes(WidgetTester tester) async {
  expect(find.byKey(const ValueKey('recovery-codes')), findsOneWidget);
  expect(
    tester
        .widget<FilledButton>(
          find.byKey(const ValueKey('continue-after-codes')),
        )
        .onPressed,
    isNull,
  );
  await tap(tester, find.byKey(const ValueKey('saved-codes')));
  await tap(tester, find.byKey(const ValueKey('continue-after-codes')));
}

void main() {
  testWidgets('device emojis can be compared without exposing a fingerprint', (
    tester,
  ) async {
    const channel = MethodChannel('connect/audio');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'identity') {
            final args = call.arguments as Map;
            expect(args['account_id'], testSession().profile.accountId);
            expect(args['local_cidn'], testSession().profile.cidn);
            return 'a' * 64;
          }
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );
    await start(
      tester,
      FakeAuthApi(),
      MemorySessionStore()..value = testSession(),
    );
    await tap(tester, find.byKey(const ValueKey('home-tab')));
    await tap(tester, find.text('Privacy & Device'));
    await tap(tester, find.byKey(const ValueKey('show-security-fingerprint')));
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text('Your Device Emojis'), findsWidgets);
    expect(find.text(List.filled(8, 'aaaaaaaa').join(' ')), findsNothing);
    expect(find.text('1. Scooter'), findsOneWidget);
    expect(find.text('12. Scooter'), findsOneWidget);
    await tap(tester, find.text('Close'));
    expect(find.byType(AlertDialog), findsNothing);
  });
  testWidgets(
    'CIDN login surfaces invalid credentials and then opens the server profile',
    (tester) async {
      final api = FakeAuthApi();
      await start(tester, api, MemorySessionStore());
      await tap(tester, find.byKey(const ValueKey('open-login')));
      await tester.enterText(
        find.byKey(const ValueKey('cidn-field')),
        testCidn,
      );
      await tester.enterText(
        find.byKey(const ValueKey('password-field')),
        'incorrect',
      );
      await tap(tester, find.byKey(const ValueKey('submit-account')));
      expect(find.byKey(const ValueKey('auth-error')), findsOneWidget);
      expect(find.byKey(const ValueKey('dialer')), findsNothing);
      await tester.enterText(
        find.byKey(const ValueKey('password-field')),
        testPassword,
      );
      await tap(tester, find.byKey(const ValueKey('submit-account')));
      expect(find.byKey(const ValueKey('dialer')), findsOneWidget);
      await tap(tester, find.byKey(const ValueKey('home-tab')));
      await tap(tester, find.byKey(const ValueKey('my-cidn')));
      expect(find.text('@alice'), findsOneWidget);
      expect(find.text('012-345-6789'), findsOneWidget);
    },
  );

  testWidgets(
    'recovery needs no CIDN, shows new codes, then prefills normal login',
    (tester) async {
      await start(tester, FakeAuthApi(), MemorySessionStore());
      await tap(tester, find.text('Forgot CIDN or Password?'));
      expect(find.byKey(const ValueKey('cidn-field')), findsNothing);
      await tester.enterText(
        find.byKey(const ValueKey('recovery-code-field')),
        testCodes().codes.first,
      );
      await newPassword(tester, 'Changed cedar mountain 72!');
      await tap(tester, find.byKey(const ValueKey('submit-account')));
      expect(find.text('012-345-6789'), findsOneWidget);
      await saveCodes(tester);
      expect(
        tester
            .widget<TextFormField>(find.byKey(const ValueKey('cidn-field')))
            .controller!
            .text,
        '012-345-6789',
      );
      expect(find.byKey(const ValueKey('dialer')), findsNothing);
      await tester.enterText(
        find.byKey(const ValueKey('password-field')),
        'Changed cedar mountain 72!',
      );
      await tap(tester, find.byKey(const ValueKey('submit-account')));
      expect(find.byKey(const ValueKey('dialer')), findsOneWidget);
    },
  );

  testWidgets(
    'settings replaces codes, changes password and requires relogin',
    (tester) async {
      final store = MemorySessionStore()..value = testSession();
      await start(tester, FakeAuthApi(), store);
      await tap(tester, find.byKey(const ValueKey('home-tab')));
      await tap(tester, find.text('Replace Recovery Codes'));
      await tester.enterText(
        find.byKey(const ValueKey('password-field')),
        testPassword,
      );
      await tap(tester, find.byKey(const ValueKey('submit-account')));
      await saveCodes(tester);
      await tap(tester, find.byKey(const ValueKey('home-tab')));
      await tap(tester, find.text('Change Password'));
      await tester.enterText(
        find.byKey(const ValueKey('password-field')),
        testPassword,
      );
      await newPassword(tester, 'Changed cedar mountain 72!');
      await tap(tester, find.byKey(const ValueKey('submit-account')));
      expect(find.byKey(const ValueKey('cidn-field')), findsOneWidget);
      expect(
        find.text('Password changed. Log in again with your new password.'),
        findsNothing,
      );
      expect(store.value, isNull);
    },
  );

  testWidgets('revoked session removes a private settings route on resume', (
    tester,
  ) async {
    final api = FakeAuthApi();
    final store = MemorySessionStore()..value = testSession();
    await start(tester, api, store);
    await tap(tester, find.byKey(const ValueKey('home-tab')));
    await tap(tester, find.text('Change Password'));
    api.revoked = true;
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pumpAndSettle();
    expect(find.text('Change Password'), findsNothing);
    expect(find.byKey(const ValueKey('cidn-field')), findsOneWidget);
    expect(store.value, isNull);
  });

  testWidgets('signup prevents submission until passwords match', (
    tester,
  ) async {
    final api = FakeAuthApi();
    await start(tester, api, MemorySessionStore());
    await tap(tester, find.byKey(const ValueKey('get-started')));
    await tester.enterText(
      find.byKey(const ValueKey('username-field')),
      'alice',
    );
    await newPassword(tester, testPassword);
    await tester.enterText(
      find.byKey(const ValueKey('confirm-password-field')),
      'does not match',
    );
    await tap(tester, find.byKey(const ValueKey('submit-account')));
    expect(api.registerCalls, 0);
    expect(find.text('Passwords do not match.'), findsOneWidget);
  });
}
