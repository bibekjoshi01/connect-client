import 'dart:io';

import 'package:connect_mobile/auth/auth_api.dart';
import 'package:connect_mobile/auth/auth_models.dart';
import 'package:connect_mobile/auth/session_store.dart';
import 'package:connect_mobile/contacts/contacts.dart';
import 'package:connect_mobile/ui/cidn_format.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'qa_support.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  WidgetController.hitTestWarningShouldBeFatal = true;

  testWidgets('live Android account, navigation and session QA', (
    tester,
  ) async {
    await requireQaInstall();
    final api = QaAuthApi();
    final store = SecureSessionStore(api.origin);
    var readyForRestart = false;
    final extraTokens = <String>[];
    addTearDown(() async {
      if (readyForRestart) return;
      final saved = await store.read();
      for (final token in [...extraTokens, if (saved != null) saved.token]) {
        try {
          await api.logout(token);
        } on AuthFailure catch (_) {
          /* Best effort QA cleanup. */
        }
      }
      await store.clear();
    });
    final previous = await store.read();
    if (previous != null) {
      try {
        await api.logout(previous.token);
      } on AuthFailure catch (_) {
        /* QA-only leftover. */
      }
    }
    await store.clear();
    final auth = await qaBoot(tester, store, api: api);
    final username = 'qa_${qaRandom(6)}';
    final password = 'Lantern river ${qaRandom()}';
    final changedPassword = 'Cobalt orchard ${qaRandom()}';
    final finalPassword = 'Willow glacier ${qaRandom()}';

    await qaTap(tester, qaKey('get-started'));
    await qaEnter(tester, 'username-field', '12invalid');
    await qaPasswords(tester, password);
    await qaTap(tester, qaKey('submit-account'));
    qaCheck(
      auth.session == null,
      'Invalid username must not create an account',
    );
    await qaEnter(tester, 'username-field', username);
    await qaPasswords(tester, 'aaaaaaaaaaaaaaa');
    await qaTap(tester, qaKey('submit-account'));
    qaCheck(
      auth.session == null && qaKey('auth-error').evaluate().isNotEmpty,
      'Live server must reject repeated weak passwords',
    );
    await qaPasswords(tester, password);
    await qaTap(tester, qaKey('submit-account'));
    qaCheck(
      auth.session != null && auth.pendingCodes != null,
      'Live signup must return a session and recovery codes',
    );
    var initial = auth.session!;
    final cidn = initial.profile.cidn;
    final originalCodes = auth.pendingCodes!.codes;
    qaCheck(
      cidnError(cidn) == null,
      'CIDN must be a valid permanent ten-digit string',
    );
    qaCheck(
      initial.expiresAt.difference(DateTime.now()).inHours >= 167 &&
          initial.expiresAt.difference(DateTime.now()).inHours <= 168,
      'Session must have seven-day absolute expiry',
    );
    qaCheck(
      (await store.read())?.token == initial.token,
      'Session must persist through real Android secure storage',
    );
    await qaTap(tester, find.text('Copy CIDN and codes'));
    final privacy = await const MethodChannel('connect/privacy')
        .invokeMapMethod<String, bool>('qaPrivacyStatus');
    qaCheck(
      privacy?['focused'] == true,
      'Keep Connect QA in the foreground during device tests',
    );
    qaCheck(
      privacy?['secure'] == true,
      'Android window must protect screenshots',
    );
    qaCheck(
      privacy?['sensitive'] == true,
      'Recovery clipboard entry must be marked sensitive',
    );
    String? clipboard;
    for (var attempt = 0; attempt < 10; attempt++) {
      clipboard = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
      if (clipboard != null && originalCodes.every(clipboard.contains)) break;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    qaCheck(
      clipboard != null && originalCodes.every(clipboard.contains),
      'Native recovery-code clipboard copy must work',
    );
    await Clipboard.setData(const ClipboardData(text: ''));
    await qaSaveCodes(tester);
    debugPrint(
      '[QA] Live signup, password screening, secure storage and protected code copy passed.',
    );

    await qaTap(tester, qaKey('home-tab'));
    await qaTap(tester, qaKey('logout'));
    await qaTap(tester, qaKey('confirm-action'));
    api.expectedLoginCidn = cidn;
    api.expectedLoginPassword = password;
    await qaEnter(tester, 'password-field', password);
    await qaTap(tester, qaKey('submit-account'));
    qaCheck(
      auth.session != null,
      'Original signup password must log in through the phone UI',
    );
    initial = auth.session!;
    debugPrint('[QA] Original CIDN/password login passed.');

    await qaTap(tester, qaKey('home-tab'));
    await qaTap(tester, find.byKey(const ValueKey('my-cidn')));
    qaCheck(
      find.text('@$username').evaluate().isNotEmpty,
      'My CIDN must show the real username',
    );
    qaCheck(
      find.text(formatCidn(cidn)).evaluate().isNotEmpty,
      'My CIDN must show the assigned CIDN',
    );
    await qaBack(tester);
    await qaTap(tester, qaKey('contacts-tab'));
    await qaTap(tester, qaKey('add-contact'));
    await qaEnter(tester, 'contact-name-field', 'QA Contact');
    await qaEnter(tester, 'contact-cidn-field', '9876543210');
    await qaTap(tester, qaKey('save-contact'));
    qaCheck(
      find.text('QA Contact').evaluate().isNotEmpty,
      'Saved contact must appear in Contacts',
    );
    await qaTap(tester, qaKey('contact-9876543210'));
    await qaEnter(tester, 'contact-name-field', 'QA Saved Contact');
    await qaTap(tester, qaKey('save-contact'));
    final contactStore = SecureContactsStore(
      api.origin,
      initial.profile.accountId,
    );
    final savedContacts = await contactStore.read();
    qaCheck(
      savedContacts.any(
        (c) => c.cidn == '9876543210' && c.name == 'QA Saved Contact',
      ),
      'Contact edits must persist through Android secure storage',
    );
    qaCheck(
      (await api.profile(initial.token)).username == username,
      'Saving contacts must preserve the account username',
    );
    await tester.enterText(qaKey('search-contacts'), 'missing contact');
    await qaSettle(tester);
    qaCheck(
      find.text('No Matching Contacts').evaluate().isNotEmpty,
      'Contact search must filter names and CIDNs',
    );
    await tester.enterText(qaKey('search-contacts'), '9876543210');
    await qaSettle(tester);
    qaCheck(
      qaKey('contact-9876543210').evaluate().isNotEmpty,
      'CIDN search must find the saved contact',
    );
    await tester.enterText(qaKey('search-contacts'), '');
    await qaSettle(tester);
    debugPrint(
      '[QA] Real Android contact add/edit, search and secure persistence passed.',
    );
    await qaTap(tester, qaKey('keypad-tab'));
    for (final digit in '12345'.split('')) {
      await qaTap(tester, qaKey('dial-$digit'));
    }
    await qaTap(tester, qaKey('start-call'));
    qaCheck(
      qaKey('call-id-error').evaluate().isNotEmpty,
      'Incomplete CIDNs must be rejected',
    );
    await Clipboard.setData(ClipboardData(text: cidn));
    await tester.ensureVisible(qaKey('paste-call-id'));
    await tester.pumpAndSettle();
    await tester.longPress(qaKey('paste-call-id'));
    await qaSettle(tester);
    qaCheck(
      tester.widget<Text>(qaKey('call-id-display')).data == formatCidn(cidn),
      'Native clipboard paste must preserve all digits',
    );
    await qaTap(tester, qaKey('contacts-tab'));
    await qaTap(tester, qaKey('keypad-tab'));
    qaCheck(
      tester.widget<Text>(qaKey('call-id-display')).data == formatCidn(cidn),
      'Tabs must retain keypad input',
    );
    // Auth QA deliberately has no calling connection and never calls another account.
    await tester.longPress(qaKey('delete-call-id'));
    await qaSettle(tester);
    debugPrint(
      '[QA] Contacts/Keypad/More navigation and native clipboard paste passed.',
    );

    await qaTap(tester, qaKey('home-tab'));
    await qaTap(tester, qaKey('appearance'));
    await qaTap(tester, qaKey('theme-dark'));
    qaCheck(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode ==
          ThemeMode.dark,
      'Dark theme must apply',
    );
    await qaTap(tester, qaKey('appearance'));
    await qaTap(tester, qaKey('theme-light'));
    await qaTap(tester, find.text('Notifications & Sounds'));
    qaCheck(
      find.text('Call Notifications').evaluate().isNotEmpty,
      'Call notifications must expose real Android controls',
    );
    qaCheck(
      find.byType(SwitchListTile).evaluate().isEmpty,
      'No simulated notification preference may be shown',
    );
    await qaBack(tester);
    await qaTap(tester, find.text('Notifications & Sounds'));
    qaCheck(
      find.text('Call Notifications').evaluate().isNotEmpty,
      'Notification settings must remain accessible after route changes',
    );
    await qaBack(tester);
    for (final page in ['Privacy & Device', 'Help & Feedback']) {
      await qaTap(tester, find.text(page));
      await qaBack(tester);
    }
    await qaTap(tester, find.byKey(const ValueKey('my-cidn')));
    await qaTap(tester, find.text('Copy CIDN'));
    qaCheck(
      (await Clipboard.getData(Clipboard.kTextPlain))?.text == formatCidn(cidn),
      'Native CIDN copy must work',
    );
    await qaBack(tester);
    await qaTap(tester, qaKey('edit-profile'));
    final renamed = '${username}_edit';
    await qaEnter(tester, 'username-field', renamed);
    await qaTap(tester, qaKey('submit-account'));
    qaCheck(
      auth.session?.profile.username == renamed &&
          auth.session?.profile.cidn == cidn,
      'Rename must update username and preserve CIDN',
    );
    qaCheck(
      auth.session?.expiresAt == initial.expiresAt,
      'Rename must not extend expiry',
    );
    qaCheck(
      (await api.profile(auth.session!.token)).username == renamed,
      'Renamed username must be saved on the live server',
    );

    await qaTap(tester, find.text('Change Password'));
    await qaEnter(tester, 'password-field', 'Wrong current password');
    await qaPasswords(tester, changedPassword);
    await qaTap(tester, qaKey('submit-account'));
    qaCheck(
      auth.session != null && qaKey('auth-error').evaluate().isNotEmpty,
      'Wrong current password must keep a valid session signed in',
    );
    await qaBack(tester);
    await qaTap(tester, find.text('Replace Recovery Codes'));
    await qaEnter(tester, 'password-field', password);
    await qaTap(tester, qaKey('submit-account'));
    qaCheck(
      auth.pendingCodes != null,
      'Code replacement must return new codes',
    );
    final replacementCodes = auth.pendingCodes!.codes;
    qaCheck(
      !replacementCodes.any(originalCodes.contains),
      'Replacement codes must be a fresh set',
    );
    qaCheck(
      auth.session?.expiresAt == initial.expiresAt,
      'Code replacement must not extend expiry',
    );
    await qaSaveCodes(tester);
    await qaStatus(
      () => api.recover(originalCodes.first, changedPassword),
      401,
      'Old recovery codes must be invalid after replacement',
    );
    debugPrint(
      '[QA] Settings, live rename, wrong-current-password handling and code rotation passed.',
    );

    // Verify encrypted-at-rest storage using this QA app sandbox only.
    final preferences = Directory(
      '/data/user/0/dev.connect.connect_mobile.qa/shared_prefs',
    );
    var checkedFiles = 0;
    await for (final file in preferences.list()) {
      if (file is! File || !file.path.endsWith('.xml')) continue;
      checkedFiles++;
      final contents = await file.readAsString();
      qaCheck(
        !contents.contains(initial.token) &&
            !contents.contains(password) &&
            !contents.contains(cidn) &&
            !replacementCodes.any(contents.contains),
        'Secrets and profile must not appear as plaintext in preferences',
      );
    }
    qaCheck(checkedFiles > 0, 'Android encrypted preferences must exist');

    await qaTap(tester, qaKey('home-tab'));
    await qaTap(tester, qaKey('logout'));
    await qaTap(tester, qaKey('confirm-action'));
    qaCheck(
      auth.session == null && await store.read() == null,
      'Logout must clear secure session storage',
    );
    await qaStatus(
      () => api.profile(initial.token),
      401,
      'Logout must revoke the server token',
    );
    await qaTap(tester, find.text('Create an Account'));
    await qaEnter(tester, 'username-field', renamed);
    await qaPasswords(tester, password);
    await qaTap(tester, qaKey('submit-account'));
    qaCheck(
      qaKey('auth-error').evaluate().isNotEmpty && auth.session == null,
      'Duplicate username must surface a server conflict',
    );
    await qaTap(tester, find.text('Back to Log In'));
    await qaEnter(tester, 'cidn-field', cidn);
    await qaEnter(tester, 'password-field', 'Wrong login password');
    await qaTap(tester, qaKey('submit-account'));
    qaCheck(
      auth.session == null && qaKey('auth-error').evaluate().isNotEmpty,
      'Wrong login password must be rejected',
    );
    await qaTap(tester, find.text('Forgot CIDN or Password?'));
    qaCheck(
      qaKey('cidn-field').evaluate().isEmpty,
      'Recovery must not require CIDN',
    );
    await qaEnter(tester, 'recovery-code-field', replacementCodes.first);
    await qaPasswords(tester, changedPassword);
    await qaTap(tester, qaKey('submit-account'));
    qaCheck(
      auth.session == null && auth.pendingCodes?.cidn == cidn,
      'Recovery must return CIDN without logging in',
    );
    final recoveredCodes = auth.pendingCodes!.codes;
    await qaSaveCodes(tester);
    qaCheck(
      tester.widget<TextFormField>(qaKey('cidn-field')).controller?.text ==
          formatCidn(cidn),
      'Recovered CIDN must prefill login',
    );
    await qaStatus(
      () => api.recover(replacementCodes.first, finalPassword),
      401,
      'Recovery-code replay must be rejected',
    );
    await qaEnter(tester, 'password-field', password);
    await qaTap(tester, qaKey('submit-account'));
    qaCheck(auth.session == null, 'Old password must fail after recovery');
    api.expectedLoginCidn = cidn;
    api.expectedLoginPassword = changedPassword;
    await qaEnter(tester, 'password-field', changedPassword);
    await qaTap(tester, qaKey('submit-account'));
    if (auth.session == null && qaKey('auth-error').evaluate().isNotEmpty) {
      debugPrint(
        '[QA] Recovery login UI: ${tester.widget<Text>(qaKey('auth-error')).data}',
      );
    }
    qaCheck(auth.session != null, 'New recovery password must log in');
    final beforeChange = auth.session!;
    await qaTap(tester, qaKey('home-tab'));
    await qaTap(tester, find.text('Change Password'));
    await qaEnter(tester, 'password-field', changedPassword);
    await qaPasswords(tester, finalPassword);
    await qaTap(tester, qaKey('submit-account'));
    qaCheck(
      auth.session == null && await store.read() == null,
      'Password change must require relogin',
    );
    await qaStatus(
      () => api.profile(beforeChange.token),
      401,
      'Password change must revoke old sessions',
    );
    await qaEnter(tester, 'password-field', finalPassword);
    await qaTap(tester, qaKey('submit-account'));
    qaCheck(auth.session != null, 'Changed password must log in');

    // Independent client login replaces the phone session; let real foreground
    // polling discover it rather than manually invoking controller validation.
    final beforeReplacement = auth.session!;
    await qaTap(tester, qaKey('home-tab'));
    await qaTap(tester, find.text('Change Password'));
    final secondClient = await AuthApi().login(cidn, finalPassword);
    extraTokens.add(secondClient.token);
    await qaStatus(
      () => api.profile(beforeReplacement.token),
      401,
      'Independent login must revoke the previous token',
    );
    final deadline = DateTime.now().add(const Duration(seconds: 45));
    while (qaKey('cidn-field').evaluate().isEmpty &&
        DateTime.now().isBefore(deadline)) {
      await tester.pump(const Duration(milliseconds: 500));
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    await qaSettle(tester);
    qaCheck(
      auth.session == null && qaKey('cidn-field').evaluate().isNotEmpty,
      'Foreground polling must sign out and close private routes',
    );
    await api.logout(secondClient.token);
    extraTokens.remove(secondClient.token);
    debugPrint(
      '[QA] Live recovery, replay protection, password change and independent-session revocation passed.',
    );

    // Recovery codes survive password changes. Recover once more using the
    // previously issued code, then leave a valid session for the restart phase.
    final recovered = await api.recover(recoveredCodes.first, finalPassword);
    qaCheck(
      recovered.cidn == cidn,
      'Password change must preserve recovery codes',
    );
    await qaEnter(tester, 'password-field', finalPassword);
    await qaTap(tester, qaKey('submit-account'));
    qaCheck(
      auth.session != null && await store.read() != null,
      'Leave a persisted QA session for process-restart testing',
    );
    await Clipboard.setData(const ClipboardData(text: ''));
    readyForRestart = true;
    await tester.pumpWidget(const SizedBox.shrink());
  }, timeout: const Timeout(Duration(minutes: 8)));
}
