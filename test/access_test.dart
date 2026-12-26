import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/app/porta_app.dart';
import 'package:porta/app/porta_theme.dart';
import 'package:porta/features/audio/presentation/now_playing_controls.dart';
import 'package:porta/features/home/premium_dock.dart';

/// Screens on a narrow phone with text twice as large. Only the layouts named
/// here are held to it so far; add a screen as it is made to fit.
void main() {
  for (final theme in [
    portaTheme(Brightness.dark),
    portaTheme(Brightness.light),
  ]) {
    testWidgets('shuffle and repeat stand out over any artwork, '
        '${theme.brightness.name}', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Scaffold(
            body: TransportToggle(
              tooltip: 'Shuffle off',
              icon: Icons.shuffle,
              on: false,
              onPressed: () {},
            ),
          ),
        ),
      );
      final icon = tester.widget<Icon>(find.byIcon(Icons.shuffle)).color!;
      final ground = tester
          .widget<Material>(
            find
                .ancestor(
                  of: find.byIcon(Icons.shuffle),
                  matching: find.byType(Material),
                )
                .first,
          )
          .color!;
      for (final artwork in [Colors.white, Colors.black]) {
        final behind = Color.alphaBlend(ground, artwork).computeLuminance();
        final ink = icon.computeLuminance();
        final high = behind > ink ? behind : ink;
        final low = behind > ink ? ink : behind;
        expect((high + .05) / (low + .05), greaterThanOrEqualTo(3));
      }
    });
  }

  for (final theme in [
    portaTheme(Brightness.dark),
    portaTheme(Brightness.light),
  ]) {
    testWidgets('the navigation labels read over any card, '
        '${theme.brightness.name}', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Scaffold(
            bottomNavigationBar: PremiumDock(
              selectedIndex: 0,
              onSelected: (_) {},
              visible: true,
            ),
          ),
        ),
      );
      Color fill(Finder of) =>
          (tester.widget<DecoratedBox>(of).decoration as BoxDecoration).color!;
      final dock = fill(
        find
            .descendant(
              of: find.byType(BackdropFilter),
              matching: find.byType(DecoratedBox),
            )
            .first,
      );
      final pill =
          (tester
                      .widget<AnimatedContainer>(
                        find.byType(AnimatedContainer).first,
                      )
                      .decoration!
                  as BoxDecoration)
              .color!;
      for (final (label, selected) in [('Home', true), ('Browse', false)]) {
        final ink = tester
            .widget<Text>(find.text(label))
            .style!
            .color!
            .computeLuminance();
        for (final card in [Colors.white, Colors.black]) {
          var ground = Color.alphaBlend(dock, card);
          // The chosen one's icon sits in a tinted pill.
          if (selected) ground = Color.alphaBlend(pill, ground);
          final under = ground.computeLuminance();
          final high = under > ink ? under : ink;
          final low = under > ink ? ink : under;
          expect(
            (high + .05) / (low + .05),
            greaterThanOrEqualTo(4.5),
            reason: '$label over $card',
          );
        }
      }
    });
  }

  for (final (place, file) in const [
    ('Recent', 'browse_page.dart'),
    ('Audio', 'audio_workspace.dart'),
  ]) {
    testWidgets('$place fits text twice as large', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final faults = <String>[];
      final report = FlutterError.onError;
      FlutterError.onError = (details) {
        if (details.toString().contains(file)) {
          faults.add('${details.exception}'.split('\n').first);
        }
      };
      addTearDown(() => FlutterError.onError = report);
      await tester.pumpWidget(PortaApp(pickFile: () async => null));
      await tester.pumpAndSettle();
      final entry = find.text(place).last;
      await tester.ensureVisible(entry);
      await tester.pumpAndSettle();
      await tester.tap(entry, warnIfMissed: false);
      await tester.pumpAndSettle();
      FlutterError.onError = report;
      expect(faults, isEmpty);
    });
  }
}
