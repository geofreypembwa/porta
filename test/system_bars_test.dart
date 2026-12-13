import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:porta/app/porta_app.dart';
import 'package:porta/app/porta_theme.dart';

void main() {
  test('the system bars are transparent with icons that suit the theme', () {
    for (final brightness in Brightness.values) {
      final style = portaSystemBars(brightness);
      expect(style.statusBarColor, Colors.transparent);
      expect(style.systemNavigationBarColor, Colors.transparent);
      expect(style.systemNavigationBarDividerColor, Colors.transparent);
      // PORTA paints the background, so the system must not add its own scrim.
      expect(style.systemNavigationBarContrastEnforced, isFalse);
      expect(
        style.statusBarIconBrightness,
        brightness == Brightness.dark ? Brightness.light : Brightness.dark,
      );
      expect(
        style.systemNavigationBarIconBrightness,
        brightness == Brightness.dark ? Brightness.light : Brightness.dark,
      );
    }
  });

  testWidgets('the app applies those bars in both dark and light themes', (
    tester,
  ) async {
    for (final brightness in Brightness.values) {
      tester.platformDispatcher.platformBrightnessTestValue = brightness;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);

      await tester.pumpWidget(PortaApp(pickFile: () async => null));
      await tester.pumpAndSettle();

      final expectedIcons = brightness == Brightness.dark
          ? Brightness.light
          : Brightness.dark;
      final styles = tester
          .widgetList<AnnotatedRegion<SystemUiOverlayStyle>>(
            find.byType(AnnotatedRegion<SystemUiOverlayStyle>),
          )
          .map((region) => region.value)
          .where(
            (value) => value.systemNavigationBarColor == Colors.transparent,
          );

      expect(styles, isNotEmpty);
      expect(
        styles.map((style) => style.statusBarIconBrightness),
        everyElement(expectedIcons),
      );
      expect(
        styles.map((style) => style.systemNavigationBarIconBrightness),
        everyElement(expectedIcons),
      );
    }
  });
}
