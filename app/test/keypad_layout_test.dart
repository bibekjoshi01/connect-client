import 'package:connect_mobile/screens/new_call_screen.dart';
import 'package:connect_mobile/ui/app_theme.dart';
import 'package:connect_mobile/ui/bottom_navigation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final (size, scale) in [
    (const Size(320, 568), 1.0),
    (const Size(320, 568), 3.0),
    (const Size(740, 360), 1.0),
    (const Size(740, 360), 3.0),
    (const Size(320, 420), 1.0),
  ]) {
    testWidgets('keypad stays fixed and usable at $size with ${scale}x text', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: SafeArea(
              child: NewCallScreen(embedded: true, onDial: (_) {}),
            ),
            bottomNavigationBar: ConnectBottomNavigation(
              selectedIndex: 0,
              onSelected: (_) {},
            ),
          ),
        ),
      );

      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is Scrollable &&
              widget.axisDirection == AxisDirection.down,
        ),
        findsNothing,
      );
      expect(find.text('ABC'), findsNothing);
      expect(find.text('+'), findsNothing);
      final eight = find.byKey(const ValueKey('dial-8'));
      expect(
        (tester.getCenter(find.text('8')) - tester.getCenter(eight)).distance,
        lessThan(0.01),
      );
      final before = tester.getCenter(eight);
      await tester.drag(eight, const Offset(0, -80));
      await tester.pumpAndSettle();
      expect(tester.getCenter(eight), before);

      expect(find.text('*'), findsNothing);
      expect(find.text('#'), findsNothing);
      for (final key in ['paste-cidn', 'choose-contact']) {
        expect(find.byKey(ValueKey(key)).hitTestable(), findsOneWidget);
      }
      await tester.tap(find.byKey(const ValueKey('start-call')));
      await tester.pump();
      expect(find.byKey(const ValueKey('call-id-error')), findsOneWidget);
      for (final digit in '0123456789'.split('')) {
        final key = find.byKey(ValueKey('dial-$digit'));
        expect(key.hitTestable(), findsOneWidget);
        await tester.tap(key);
        await tester.pump();
      }
      expect(find.text('012-345-6789'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('start-call')).hitTestable(),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('delete-call-id')));
      await tester.pump();
      expect(find.text('012-345-678'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
