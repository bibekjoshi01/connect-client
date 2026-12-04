import 'package:connect_mobile/app/connect_app.dart';
import 'package:connect_mobile/auth/auth_controller.dart';

import 'auth_fakes.dart';

import 'package:connect_mobile/app/connect_scope.dart';
import 'package:connect_mobile/models/call_drivers.dart';
import 'package:connect_mobile/models/call_log.dart';
import 'package:connect_mobile/models/call_session.dart';
import 'package:connect_mobile/models/connect_store.dart';
import 'package:connect_mobile/models/sample_data.dart';
import 'package:connect_mobile/screens/call_preview_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const sampleCallId = testCidn;

ConnectApp testApp(WidgetTester tester) {
  final auth = AuthController(api: FakeAuthApi(), store: MemorySessionStore());
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
  });
  return ConnectApp(auth: auth);
}

Future<void> tapVisible(WidgetTester tester, Finder finder) async {
  await tester.pumpAndSettle();
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> enterPreview(WidgetTester tester, {String name = 'alice'}) async {
  await tapVisible(tester, find.byKey(const ValueKey('get-started')));
  await tester.enterText(find.byKey(const ValueKey('username-field')), name);
  await tester.enterText(
    find.byKey(const ValueKey('new-password-field')),
    testPassword,
  );
  await tester.enterText(
    find.byKey(const ValueKey('confirm-password-field')),
    testPassword,
  );
  await tapVisible(tester, find.byKey(const ValueKey('submit-account')));
  await tapVisible(tester, find.byKey(const ValueKey('saved-codes')));
  await tapVisible(tester, find.byKey(const ValueKey('continue-after-codes')));
}

/// Shows the call screen over a demo store and session the test controls.
Future<(ConnectStore, CallSession, DemoCallDriver)> pumpCall(
  WidgetTester tester, {
  bool demo = true,
}) async {
  // Empty history so the calls made here are the newest entries.
  final store = ConnectStore(contacts: sampleContacts());
  final driver = DemoCallDriver(incomingCidn: '3017724416');
  final session = CallSession(
    driver: demo ? driver : OfflineCallDriver(),
    clock: () => tester.binding.clock.now(),
    onCallEnded: store.addCallEntry,
  );
  addTearDown(session.dispose);
  addTearDown(store.dispose);
  await tester.pumpWidget(
    ConnectScope(
      store: store,
      session: session,
      child: const MaterialApp(home: CallPreviewScreen()),
    ),
  );
  return (store, session, driver);
}

Future<void> menu(WidgetTester tester, String key) =>
    tapVisible(tester, find.byKey(ValueKey(key)));

Future<void> dial(WidgetTester tester, String value) async {
  for (final character in value.split('')) {
    await tapVisible(tester, find.byKey(ValueKey('dial-$character')));
  }
}

void main() {
  testWidgets(
    'signup validates credentials then displays the permanent CIDN and recovery codes',
    (tester) async {
      await tester.pumpWidget(testApp(tester));
      await tester.pumpAndSettle();
      await tapVisible(tester, find.byKey(const ValueKey('get-started')));
      for (final name in ['', 'bad name', '12alice']) {
        await tester.enterText(
          find.byKey(const ValueKey('username-field')),
          name,
        );
        await tapVisible(tester, find.byKey(const ValueKey('submit-account')));
        expect(find.textContaining('Use 3–32'), findsOneWidget);
      }
      await tester.enterText(
        find.byKey(const ValueKey('username-field')),
        'Alice_7',
      );
      await tester.enterText(
        find.byKey(const ValueKey('new-password-field')),
        testPassword,
      );
      await tester.enterText(
        find.byKey(const ValueKey('confirm-password-field')),
        testPassword,
      );
      await tapVisible(tester, find.byKey(const ValueKey('submit-account')));
      expect(find.text(testCidn), findsOneWidget);
      expect(find.byKey(const ValueKey('dialer')), findsNothing);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('connect/privacy'),
        (_) async => null,
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel('connect/privacy'),
          null,
        ),
      );
      await tapVisible(tester, find.text('Copy CIDN and codes'));
      expect(
        find.text('Copied. Save privately, then clear your clipboard.'),
        findsOneWidget,
      );
      await tapVisible(tester, find.byKey(const ValueKey('saved-codes')));
      await tapVisible(
        tester,
        find.byKey(const ValueKey('continue-after-codes')),
      );
      expect(find.byKey(const ValueKey('dialer')), findsOneWidget);
      await menu(tester, 'open-settings');
      expect(find.text('@alice_7'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'dialer validates CIDNs, handles clipboard failures and opens preview controls',
    (tester) async {
      await tester.pumpWidget(testApp(tester));
      await tester.pumpAndSettle();
      await enterPreview(tester);
      expect(find.byType(TextField), findsNothing);
      await dial(tester, '12345');
      await tapVisible(tester, find.byKey(const ValueKey('preview-call')));
      expect(find.text('Enter a 10-digit CIDN.'), findsOneWidget);
      String? clipboard = 'g' * 32;
      bool fails = false;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method != 'Clipboard.getData') return null;
          if (fails) throw PlatformException(code: 'unavailable');
          return clipboard == null ? null : {'text': clipboard};
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      for (final value in ['g' * 32, '${sampleCallId}0', null]) {
        clipboard = value;
        await tapVisible(tester, find.byKey(const ValueKey('paste-call-id')));
        expect(find.text('Paste a 10-digit CIDN.'), findsOneWidget);
        expect(find.text('5/10'), findsOneWidget);
      }
      fails = true;
      await tapVisible(tester, find.byKey(const ValueKey('paste-call-id')));
      expect(find.textContaining('Unable to paste.'), findsOneWidget);
      fails = false;
      clipboard = '  ${sampleCallId.toUpperCase()}  ';
      await tapVisible(tester, find.byKey(const ValueKey('paste-call-id')));
      await tapVisible(tester, find.byKey(const ValueKey('preview-call')));
      expect(find.text('Not connected'), findsOneWidget);
      await tapVisible(tester, find.byKey(const ValueKey('mute-control')));
      expect(find.text('Unmute'), findsOneWidget);
      await tapVisible(tester, find.byKey(const ValueKey('speaker-control')));
      expect(
        tester
            .widget<IconButton>(find.byKey(const ValueKey('speaker-control')))
            .isSelected,
        isTrue,
      );
      await tapVisible(
        tester,
        find.byKey(const ValueKey('close-call-preview')),
      );
      expect(find.text('0/10'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'keypad caps, deletes and clears; Home and Settings preserve input',
    (tester) async {
      await tester.pumpWidget(testApp(tester));
      await tester.pumpAndSettle();
      await enterPreview(tester);
      await dial(tester, sampleCallId);
      await dial(tester, '0');
      expect(find.text('10/10'), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('call-id-display'))).data,
        '0123456789',
      );
      await tapVisible(tester, find.byKey(const ValueKey('home-tab')));
      expect(find.byKey(const ValueKey('account-home')), findsOneWidget);
      expect(find.text('@alice'), findsOneWidget);
      expect(find.text(testCidn), findsOneWidget);
      await menu(tester, 'open-settings');
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tapVisible(tester, find.byKey(const ValueKey('keypad-tab')));
      expect(find.text('10/10'), findsOneWidget);
      await tapVisible(tester, find.byKey(const ValueKey('home-tab')));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('dialer')), findsOneWidget);
      await tapVisible(tester, find.byKey(const ValueKey('delete-call-id')));
      expect(find.text('9/10'), findsOneWidget);
      await tester.longPress(find.byKey(const ValueKey('delete-call-id')));
      await tester.pumpAndSettle();
      expect(find.text('0/10'), findsOneWidget);
    },
  );

  testWidgets('profile editing, themes, settings pages and logout', (
    tester,
  ) async {
    await tester.pumpWidget(testApp(tester));
    await tester.pumpAndSettle();
    await enterPreview(tester);
    await menu(tester, 'open-settings');
    await tapVisible(tester, find.byKey(const ValueKey('appearance')));
    await tapVisible(tester, find.byKey(const ValueKey('theme-light')));
    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
      ThemeMode.light,
    );
    await tapVisible(tester, find.byKey(const ValueKey('edit-profile')));
    await tester.enterText(
      find.byKey(const ValueKey('username-field')),
      'new_name',
    );
    await tapVisible(tester, find.byKey(const ValueKey('submit-account')));
    expect(find.text('@new_name'), findsOneWidget);
    for (final page in [
      'My CIDN',
      'Notifications & sounds',
      'Privacy & device',
      'Help & feedback',
    ]) {
      await tapVisible(tester, find.text(page));
      expect(tester.takeException(), isNull);
      await tester.pageBack();
      await tester.pumpAndSettle();
    }
    await tapVisible(tester, find.text('Notifications & sounds'));
    await tapVisible(
      tester,
      find.widgetWithText(SwitchListTile, 'Call notifications'),
    );
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    await menu(tester, 'open-settings');
    await tapVisible(tester, find.text('Notifications & sounds'));
    expect(
      tester
          .widget<SwitchListTile>(
            find.widgetWithText(SwitchListTile, 'Call notifications'),
          )
          .value,
      isFalse,
    );
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tapVisible(tester, find.byKey(const ValueKey('logout')));
    await tapVisible(tester, find.text('Cancel'));
    expect(find.text('@new_name'), findsOneWidget);
    await tapVisible(tester, find.byKey(const ValueKey('logout')));
    await tapVisible(tester, find.byKey(const ValueKey('confirm-action')));
    expect(find.byKey(const ValueKey('cidn-field')), findsOneWidget);
    await tapVisible(tester, find.text('Create an account'));
    await tester.enterText(
      find.byKey(const ValueKey('username-field')),
      'alice',
    );
    await tester.enterText(
      find.byKey(const ValueKey('new-password-field')),
      testPassword,
    );
    await tester.enterText(
      find.byKey(const ValueKey('confirm-password-field')),
      testPassword,
    );
    await tapVisible(tester, find.byKey(const ValueKey('submit-account')));
    await tapVisible(tester, find.byKey(const ValueKey('saved-codes')));
    await tapVisible(
      tester,
      find.byKey(const ValueKey('continue-after-codes')),
    );
    await menu(tester, 'open-settings');
    expect(find.text('@alice'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('demo call rings, connects, counts time and is logged', (
    tester,
  ) async {
    final (store, session, _) = await pumpCall(tester);
    session.start(sampleCallId);
    await tester.pump();
    expect(find.text('Calling…'), findsOneWidget);
    expect(find.text('Not connected'), findsOneWidget);
    expect(find.text('Demo call'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Ringing…'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(session.phase, CallPhase.active);
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('00:03'), findsOneWidget);
    await tapVisible(tester, find.byKey(const ValueKey('end-call')));
    expect(find.text('Call ended'), findsOneWidget);
    expect(store.callLog.first.cidn, sampleCallId);
    expect(store.callLog.first.outcome, CallOutcome.answered);
    await tapVisible(tester, find.byKey(const ValueKey('call-again')));
    expect(find.text('Calling…'), findsOneWidget);
    session.end();
    await tester.pump();
  });

  testWidgets('incoming demo calls can be accepted or declined', (
    tester,
  ) async {
    final (store, session, driver) = await pumpCall(tester);
    driver.simulate(DemoScenario.incomingCall);
    await tester.pump();
    expect(find.text('Incoming voice call'), findsOneWidget);
    expect(find.text('Maya Chen'), findsOneWidget);
    await tapVisible(tester, find.byKey(const ValueKey('accept-call')));
    expect(session.phase, CallPhase.active);
    session.end();
    await tester.pump();
    session.reset();
    driver.simulate(DemoScenario.incomingCall);
    await tester.pump();
    await tapVisible(tester, find.byKey(const ValueKey('end-call')));
    expect(find.text('Call declined'), findsOneWidget);
    expect(store.callLog.first.outcome, CallOutcome.declined);
  });

  for (final scenario in [
    DemoScenario.busy,
    DemoScenario.noAnswer,
    DemoScenario.reconnecting,
    DemoScenario.poorConnection,
    DemoScenario.remoteHangUp,
  ]) {
    testWidgets('demo scenario ${scenario.name} is shown from the menu', (
      tester,
    ) async {
      final (_, session, _) = await pumpCall(tester);
      session.start(sampleCallId);
      final beforeAnswer =
          scenario == DemoScenario.busy || scenario == DemoScenario.noAnswer;
      await tester.pump(Duration(seconds: beforeAnswer ? 1 : 3));
      await tapVisible(tester, find.byKey(const ValueKey('demo-scenarios')));
      await tapVisible(
        tester,
        find.byWidgetPredicate(
          (w) => w is PopupMenuItem<DemoScenario> && w.value == scenario,
        ),
      );
      final status = tester
          .widget<Text>(find.byKey(const ValueKey('call-status')))
          .data;
      expect(status, switch (scenario) {
        DemoScenario.busy => 'Line busy',
        DemoScenario.noAnswer => 'No answer',
        DemoScenario.reconnecting => 'Reconnecting…',
        DemoScenario.remoteHangUp => 'Call ended',
        _ => isNotEmpty,
      });
      if (scenario == DemoScenario.poorConnection) {
        expect(find.text('Poor connection'), findsOneWidget);
      }
      session.end();
      await tester.pump(const Duration(seconds: 4));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('without demo calls, calls end as not connected', (tester) async {
    final (store, session, _) = await pumpCall(tester, demo: false);
    session.start(sampleCallId);
    await tester.pumpAndSettle();
    expect(find.text('Not connected to Connect'), findsOneWidget);
    expect(find.text('Call preview'), findsOneWidget);
    expect(store.callLog.first.outcome, CallOutcome.notConnected);
  });

  for (final layout in [
    (const Size(320, 568), 3.0),
    (const Size(740, 360), 1.0),
  ]) {
    testWidgets('call states remain usable at ${layout.$1} and ${layout.$2}x', (
      tester,
    ) async {
      tester.view.physicalSize = layout.$1;
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = layout.$2;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final (_, session, driver) = await pumpCall(tester);
      Future<void> check() async {
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(find.text('Not connected'), findsOneWidget);
      }

      driver.simulate(DemoScenario.incomingCall);
      await check();
      session.accept();
      await check();
      driver.simulate(DemoScenario.reconnecting);
      await check();
      session.end();
      await check();
      session.reset();
      session.start('3024419908');
      await check();
      driver.simulate(DemoScenario.busy);
      await check();
    });
  }

  for (final scale in [1.0, 2.0, 3.0]) {
    testWidgets('small screen supports main flows at ${scale}x text', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(testApp(tester));
      await tester.pumpAndSettle();
      await enterPreview(tester);
      expect(tester.takeException(), isNull);
      await tapVisible(tester, find.byKey(const ValueKey('home-tab')));
      expect(tester.takeException(), isNull);
      await tapVisible(tester, find.byKey(const ValueKey('recents-tab')));
      await tapVisible(tester, find.byKey(const ValueKey('filter-missed')));
      expect(tester.takeException(), isNull);
      await tapVisible(tester, find.byKey(const ValueKey('contacts-tab')));
      await tapVisible(tester, find.text('Maya Chen'));
      expect(tester.takeException(), isNull);
      await tapVisible(tester, find.byKey(const ValueKey('edit-contact')));
      expect(tester.takeException(), isNull);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tapVisible(tester, find.byKey(const ValueKey('keypad-tab')));
      await dial(tester, sampleCallId);
      await tapVisible(tester, find.byKey(const ValueKey('preview-call')));
      await tapVisible(
        tester,
        find.byKey(const ValueKey('close-call-preview')),
      );
      await menu(tester, 'open-settings');
      await tapVisible(tester, find.byKey(const ValueKey('appearance')));
      await tapVisible(tester, find.byKey(const ValueKey('theme-light')));
      for (final page in [
        'My CIDN',
        'Notifications & sounds',
        'Privacy & device',
        'Help & feedback',
        'Calling',
      ]) {
        await tapVisible(tester, find.text(page));
        expect(tester.takeException(), isNull);
        await tester.pageBack();
        await tester.pumpAndSettle();
      }
      expect(tester.takeException(), isNull);
    });
  }
}
