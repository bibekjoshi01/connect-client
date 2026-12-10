import 'dart:async';

import 'package:connect_mobile/app/connect_app.dart';
import 'package:connect_mobile/auth/auth_controller.dart';
import 'package:connect_mobile/calling/call_controller.dart';
import 'package:connect_mobile/calling/signaling_models.dart';
import 'package:connect_mobile/screens/new_call_screen.dart';
import 'package:connect_mobile/ui/bottom_navigation.dart';

import 'auth_fakes.dart';
import 'call_fakes.dart';
import 'voice_fakes.dart';
import 'contact_fakes.dart';

import 'package:connect_mobile/recents/recents.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const sampleCallId = testCidn;

ConnectApp testApp(WidgetTester tester) {
  final auth = AuthController(api: FakeAuthApi(), store: MemorySessionStore());
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
  });
  final calls = responsiveCalls();
  return ConnectApp(
    auth: auth,
    calls: calls,
    voice: fixtureVoice(calls, () => auth.session),
    contactsStore: (_, _) => MemoryContactsStore(),
    recentsStore: (_, _) => MemoryRecentsStore(),
  );
}

Future<void> tapVisible(WidgetTester tester, Finder finder) async {
  await tester.pumpAndSettle();
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> enterAccount(WidgetTester tester, {String name = 'alice'}) async {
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

void expectDigits(WidgetTester tester, int count) {
  final text = tester
      .widget<TextField>(find.byKey(const ValueKey('call-id-display')))
      .controller!
      .text;
  expect(text.replaceAll(RegExp(r'[^0-9]'), '').length, count);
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
    'an outgoing Busy reply saves the recipient username in Recents',
    (tester) async {
      final history = MemoryRecentsStore();
      final auth = AuthController(
        api: FakeAuthApi(),
        store: MemorySessionStore()..value = testSession(),
      );
      late FakeSignalConnection socket;
      final calls = CallController(
        connect: (_) async {
          final connection = FakeSignalConnection();
          socket = connection;
          scheduleMicrotask(
            () => connection.event(const SignalEvent(type: 'ready')),
          );
          return connection;
        },
      );
      await tester.pumpWidget(
        ConnectApp(
          auth: auth,
          calls: calls,
          voice: fixtureVoice(calls, () => auth.session),
          contactsStore: (_, _) => MemoryContactsStore(),
          recentsStore: (_, _) => history,
        ),
      );
      addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
      await tester.pumpAndSettle();
      calls.invite(peerCidn);
      socket.event(
        SignalEvent.fromJson({
          'type': 'error',
          'request_id': socket.commands.single['request_id'],
          'error': 'busy',
          'peer': {'cidn': peerCidn, 'username': 'bob'},
        }),
      );
      await tester.pumpAndSettle();
      expect(calls.call?.reason, 'busy');
      expect((await history.read()).single.username, 'bob');
    },
  );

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
      expect(find.text('012-345-6789'), findsOneWidget);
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
      await menu(tester, 'home-tab');
      expect(find.byKey(const ValueKey('preview-username')), findsNothing);
      await tapVisible(tester, find.byKey(const ValueKey('my-cidn')));
      expect(find.text('@alice_7'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'dialer validates CIDNs, handles clipboard failures and sends a real call command',
    (tester) async {
      await tester.pumpWidget(testApp(tester));
      await tester.pumpAndSettle();
      await enterAccount(tester);
      final field = tester.widget<TextField>(
        find.byKey(const ValueKey('call-id-display')),
      );
      expect(field.keyboardType, TextInputType.none);
      final paste = find.byKey(const ValueKey('paste-cidn'));
      await dial(tester, '12345');
      await tapVisible(tester, find.byKey(const ValueKey('start-call')));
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
        await tapVisible(tester, paste);
        expect(find.text('Enter a 10-digit CIDN.'), findsOneWidget);
        expectDigits(tester, 5);
      }
      fails = true;
      await tapVisible(tester, paste);
      expect(find.textContaining('Unable to paste.'), findsOneWidget);
      fails = false;
      clipboard = '  ${sampleCallId.toUpperCase()}  ';
      await tapVisible(tester, paste);
      await tapVisible(tester, find.byKey(const ValueKey('start-call')));
      expect(
        find.text('You can’t call yourself. Enter someone else’s CIDN.'),
        findsOneWidget,
      );
      clipboard = '987-654-3210';
      await tapVisible(tester, paste);
      await tapVisible(tester, find.byKey(const ValueKey('start-call')));
      expect(find.text('Calling…'), findsOneWidget);
      expect(find.text('Securing your call…'), findsOneWidget);
      expect(find.byKey(const ValueKey('mute-control')), findsNothing);
      await tapVisible(tester, find.byKey(const ValueKey('end-call')));
      expect(find.text('Call cancelled'), findsOneWidget);
      await tapVisible(tester, find.byKey(const ValueKey('close-call')));
      expectDigits(tester, 10);
      await tapVisible(tester, find.byKey(const ValueKey('recents-tab')));
      expect(find.text('Not answered'), findsOneWidget);
      await tapVisible(tester, find.byKey(const ValueKey('filter-missed')));
      expect(find.text('No Missed Calls'), findsOneWidget);
      expect(find.byKey(const ValueKey('open-keypad')), findsNothing);
      expect(find.byType(FloatingActionButton), findsNothing);
      await tapVisible(tester, find.byKey(const ValueKey('keypad-tab')));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'centered keypad retains input across Contacts and Settings; back returns to Keypad',
    (tester) async {
      await tester.pumpWidget(testApp(tester));
      await tester.pumpAndSettle();
      await enterAccount(tester);
      final navigation = find.byType(ConnectBottomNavigation);
      final tabs = tester.widget<ConnectBottomNavigation>(navigation);
      expect(
        tester
            .widgetList<Text>(
              find.descendant(of: navigation, matching: find.byType(Text)),
            )
            .map((label) => label.data),
        ['Keypad', 'Recents', 'Contacts', 'Settings'],
      );
      expect(tabs.selectedIndex, 0);
      await dial(tester, sampleCallId);
      await dial(tester, '0');
      expectDigits(tester, 10);
      expect(find.text('012-345-6789'), findsOneWidget);
      // Switch again before the previous selection animation has finished.
      for (final key in [
        'recents-tab',
        'contacts-tab',
        'home-tab',
        'keypad-tab',
      ]) {
        await tester.tap(find.byKey(ValueKey(key)));
        await tester.pump(const Duration(milliseconds: 60));
        expect(tester.takeException(), isNull);
      }
      await tester.pumpAndSettle();
      expectDigits(tester, 10);
      await tapVisible(tester, find.byKey(const ValueKey('contacts-tab')));
      expect(find.text('No Contacts Yet'), findsOneWidget);
      expect(find.byKey(const ValueKey('more-tab')), findsNothing);
      expect(find.byKey(const ValueKey('open-settings')), findsNothing);
      await menu(tester, 'home-tab');
      expect(find.byKey(const ValueKey('edit-profile')), findsOneWidget);
      await tapVisible(tester, find.byKey(const ValueKey('keypad-tab')));
      expectDigits(tester, 10);
      await tapVisible(tester, find.byKey(const ValueKey('contacts-tab')));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('dialer')), findsOneWidget);
      await tapVisible(tester, find.byKey(const ValueKey('delete-call-id')));
      expectDigits(tester, 9);
      await tester.longPress(find.byKey(const ValueKey('delete-call-id')));
      await tester.pumpAndSettle();
      expectDigits(tester, 0);
    },
  );

  testWidgets(
    'reserved CIDNs explain the restriction and valid grouped numbers dial as raw digits',
    (tester) async {
      final attempts = <String>[];
      await tester.pumpWidget(
        MaterialApp(home: NewCallScreen(onDial: attempts.add)),
      );
      await dial(tester, '8888888888');
      expect(find.text('888-888-8888'), findsOneWidget);
      expectDigits(tester, 10);
      await tapVisible(tester, find.byKey(const ValueKey('start-call')));
      expect(find.text('This CIDN is reserved.'), findsOneWidget);
      expect(attempts, isEmpty);
      await tester.longPress(find.byKey(const ValueKey('delete-call-id')));
      await tester.pumpAndSettle();
      await dial(tester, peerCidn);
      expect(find.text('987-654-3210'), findsOneWidget);
      await tapVisible(tester, find.byKey(const ValueKey('start-call')));
      expect(attempts, [peerCidn]);
      expect(find.byKey(const ValueKey('call-id-error')), findsNothing);
    },
  );

  testWidgets('profile editing, themes, settings pages and logout', (
    tester,
  ) async {
    const appInfo = MethodChannel('connect/app_info');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(appInfo, (
      call,
    ) async {
      expect(call.method, 'readVersion');
      return {'version': '9.8.7', 'build': '321'};
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        appInfo,
        null,
      ),
    );
    await tester.pumpWidget(testApp(tester));
    await tester.pumpAndSettle();
    await enterAccount(tester);
    await menu(tester, 'home-tab');
    expect(find.text('Connect 9.8.7 (321)'), findsOneWidget);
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
    await tapVisible(tester, find.byKey(const ValueKey('my-cidn')));
    expect(find.text('@new_name'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    for (final page in [
      find.byKey(const ValueKey('my-cidn')),
      find.text('Notifications & Sounds'),
      find.text('Privacy & Device'),
      find.text('Help & Feedback'),
    ]) {
      await tapVisible(tester, page);
      expect(tester.takeException(), isNull);
      await tester.pageBack();
      await tester.pumpAndSettle();
    }
    await tapVisible(tester, find.text('Notifications & Sounds'));
    expect(find.text('Ringtone & Vibration'), findsOneWidget);
    expect(find.text('Save Connect Ringtone'), findsNothing);
    expect(find.byType(SwitchListTile), findsNWidgets(2));
    for (final key in ['keypad-tones', 'call-sounds']) {
      final toggle = tester.widget<SwitchListTile>(find.byKey(ValueKey(key)));
      expect(toggle.value, isTrue);
      expect(toggle.onChanged, isNull);
    }
    expect(find.text('Call Notifications'), findsOneWidget);
    expect(find.text('Lock Screen'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tapVisible(tester, find.byKey(const ValueKey('logout')));
    await tapVisible(tester, find.text('Cancel'));
    expect(find.byKey(const ValueKey('edit-profile')), findsOneWidget);
    await tapVisible(tester, find.byKey(const ValueKey('logout')));
    await tapVisible(tester, find.byKey(const ValueKey('confirm-action')));
    expect(find.byKey(const ValueKey('cidn-field')), findsOneWidget);
    await tapVisible(tester, find.text('Create an Account'));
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
    await menu(tester, 'home-tab');
    await tapVisible(tester, find.byKey(const ValueKey('my-cidn')));
    expect(find.text('@alice'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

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
      await enterAccount(tester);
      expect(tester.takeException(), isNull);
      await tapVisible(tester, find.byKey(const ValueKey('contacts-tab')));
      expect(tester.takeException(), isNull);
      await tapVisible(tester, find.byKey(const ValueKey('keypad-tab')));
      await dial(tester, peerCidn);
      await tapVisible(tester, find.byKey(const ValueKey('start-call')));
      await tapVisible(tester, find.byKey(const ValueKey('end-call')));
      await tapVisible(tester, find.byKey(const ValueKey('close-call')));
      await menu(tester, 'home-tab');
      await tapVisible(tester, find.byKey(const ValueKey('appearance')));
      await tapVisible(tester, find.byKey(const ValueKey('theme-light')));
      for (final page in [
        find.byKey(const ValueKey('my-cidn')),
        find.text('Notifications & Sounds'),
        find.text('Privacy & Device'),
        find.text('Help & Feedback'),
      ]) {
        await tapVisible(tester, page);
        expect(tester.takeException(), isNull);
        await tester.pageBack();
        await tester.pumpAndSettle();
      }
      expect(tester.takeException(), isNull);
    });
  }
}
