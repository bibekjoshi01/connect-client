import 'package:connect_mobile/app/connect_app.dart';
import 'package:connect_mobile/app/theme_preferences.dart';
import 'package:connect_mobile/auth/auth_controller.dart';
import 'package:connect_mobile/recents/recents.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'auth_fakes.dart';
import 'call_fakes.dart';
import 'contact_fakes.dart';

void main() {
  const channel = MethodChannel('connect/preferences');

  testWidgets(
    'appearance follows the phone until a saved choice overrides it',
    (tester) async {
      String? saved;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        if (call.method == 'readTheme') return saved;
        if (call.method == 'writeTheme') {
          saved = call.arguments as String;
          return true;
        }
        return null;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      const preferences = ThemePreferences();
      expect(await preferences.read(), ThemeMode.system);
      final dispatcher = tester.platformDispatcher;
      dispatcher.platformBrightnessTestValue = Brightness.dark;
      addTearDown(dispatcher.clearPlatformBrightnessTestValue);
      final dialer = find.byKey(const ValueKey('dialer'));
      for (final choice in [
        ThemeMode.dark,
        ThemeMode.system,
        ThemeMode.light,
      ]) {
        final theme = await preferences.read();
        await tester.pumpWidget(
          ConnectApp(
            initialThemeMode: theme,
            themePreferences: preferences,
            auth: AuthController(
              api: FakeAuthApi(),
              store: MemorySessionStore()..value = testSession(),
            ),
            calls: offlineCalls(),
            contactsStore: (_, _) => MemoryContactsStore(),
            recentsStore: (_, _) => MemoryRecentsStore(),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
          theme,
        );
        if (saved == null) {
          expect(Theme.of(tester.element(dialer)).brightness, Brightness.dark);
          dispatcher.platformBrightnessTestValue = Brightness.light;
          await tester.pumpAndSettle();
          expect(Theme.of(tester.element(dialer)).brightness, Brightness.light);
        }
        await tester.tap(find.byKey(const ValueKey('home-tab')));
        await tester.pumpAndSettle();
        final appearance = find.byKey(const ValueKey('appearance'));
        await tester.ensureVisible(appearance);
        await tester.tap(appearance);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(ValueKey('theme-${choice.name}')));
        await tester.pumpAndSettle();
        expect(saved, choice.name);
        if (choice == ThemeMode.dark) {
          expect(
            Theme.of(tester.element(appearance)).brightness,
            Brightness.dark,
          );
        }
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        expect(await const ThemePreferences().read(), choice);
      }
    },
  );

  testWidgets(
    'unavailable preferences keep startup usable and failed writes are reported',
    (tester) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        throw PlatformException(code: 'unavailable');
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      expect(await const ThemePreferences().read(), ThemeMode.system);
      await expectLater(
        const ThemePreferences().write(ThemeMode.dark),
        throwsA(isA<PlatformException>()),
      );
    },
  );
}
