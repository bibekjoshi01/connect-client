import 'package:connect_mobile/auth/auth_api.dart';
import 'package:connect_mobile/auth/session_store.dart';
import 'package:connect_mobile/contacts/contacts.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'qa_support.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'restore after process restart, offline startup and absolute expiry',
    (tester) async {
      await requireQaInstall();
      final api = AuthApi();
      final store = SecureSessionStore(api.origin);
      final saved = await store.read();
      qaCheck(
        saved != null && saved.profile.username.startsWith('qa_'),
        'First run live_auth_test.dart and preserve its QA data',
      );
      var auth = await qaBoot(tester, store);
      qaCheck(
        auth.session?.token == saved!.token &&
            auth.session?.expiresAt == saved.expiresAt,
        'Real Android process restart must restore the same session without extending expiry',
      );
      qaCheck(
        qaKey('dialer').evaluate().isNotEmpty,
        'Restored session must open the keypad',
      );
      final contacts = SecureContactsStore(api.origin, saved.profile.accountId);
      qaCheck(
        (await contacts.read()).any(
          (c) => c.cidn == '9876543210' && c.name == 'QA Saved Contact',
        ),
        'Saved contacts must survive a real Android process restart',
      );
      await qaTap(tester, qaKey('contacts-tab'));
      await qaTap(tester, qaKey('contact-9876543210'));
      await qaTap(tester, qaKey('delete-contact'));
      await qaTap(tester, qaKey('confirm-action'));
      qaCheck(
        (await contacts.read()).isEmpty,
        'Confirmed deletion must persist through Android secure storage',
      );
      debugPrint(
        '[QA] Real Android contact restart and confirmed deletion passed.',
      );

      auth = await qaBoot(
        tester,
        store,
        api: AuthApi(
          baseUrl: Uri.parse('http://127.0.0.1:1'),
          timeout: const Duration(seconds: 2),
        ),
      );
      qaCheck(
        auth.startupError != null && auth.session == null,
        'Unavailable backend must show retry instead of trusting an unverified session',
      );
      qaCheck(
        (await store.read())?.token == saved.token,
        'Offline startup must preserve encrypted session data',
      );
      auth = await qaBoot(tester, store);
      qaCheck(
        auth.session?.token == saved.token,
        'Connectivity recovery must restore the saved session',
      );

      auth = await qaBoot(
        tester,
        store,
        now: () => DateTime.now().add(const Duration(days: 8)),
      );
      qaCheck(
        auth.session == null && await store.read() == null,
        'Absolute expiry must remove the device session',
      );
      qaCheck(
        qaKey('cidn-field').evaluate().isNotEmpty,
        'Expired session must require login',
      );
      await api.logout(saved.token);
      await qaStatus(
        () => api.profile(saved.token),
        401,
        'Cleanup must revoke the final QA token',
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
