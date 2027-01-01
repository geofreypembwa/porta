import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/app/app_info.dart';
import 'package:porta/app/porta_theme.dart';

import 'dart:io';

void main() {
  test('dark palette matches the BRISK specification', () {
    const palette = PortaPalette.dark;
    expect(palette.background, const Color(0xFF100F0E));
    expect(palette.surface, const Color(0xFF1B1815));
    expect(palette.raised, const Color(0xFF24201B));
    expect(palette.text, const Color(0xFFFBF5EB));
    expect(palette.muted, const Color(0xFFC0B3A4));
    expect(palette.accent, const Color(0xFFFFAC63));
    expect(palette.moss, const Color(0xFFCAD48C));
    expect(palette.clay, const Color(0xFFF4A98A));
    expect(palette.amber, const Color(0xFFEDC875));
  });

  test('light palette matches the BRISK specification', () {
    const palette = PortaPalette.light;
    expect(palette.background, const Color(0xFFF9F3E9));
    expect(palette.surface, const Color(0xFFFFFAF3));
    expect(palette.raised, const Color(0xFFF0E5D7));
    expect(palette.text, const Color(0xFF241A13));
    expect(palette.muted, const Color(0xFF544538));
    expect(palette.accent, const Color(0xFF8D3916));
  });

  test('themes use the palette, Inter body text and Jakarta headings', () {
    for (final brightness in Brightness.values) {
      final theme = portaTheme(brightness);
      final palette = theme.extension<PortaPalette>()!;
      expect(theme.brightness, brightness);
      expect(theme.scaffoldBackgroundColor, palette.background);
      expect(theme.colorScheme.primary, palette.accent);
      expect(theme.colorScheme.onSurface, palette.text);
      expect(theme.textTheme.bodyMedium?.fontFamily, 'Inter');
      expect(theme.textTheme.titleLarge?.fontFamily, 'Plus Jakarta Sans');
      expect(theme.textTheme.headlineMedium?.fontFamily, 'Plus Jakarta Sans');
    }
  });

  test('primary text is readable on its surface in both themes', () {
    double contrast(Color a, Color b) {
      final l1 = a.computeLuminance();
      final l2 = b.computeLuminance();
      return (l1 > l2 ? l1 + .05 : l2 + .05) / (l1 > l2 ? l2 + .05 : l1 + .05);
    }

    for (final palette in [PortaPalette.dark, PortaPalette.light]) {
      expect(contrast(palette.text, palette.background), greaterThan(7));
      expect(contrast(palette.text, palette.surface), greaterThan(7));
      expect(contrast(palette.muted, palette.surface), greaterThan(4.5));
      expect(contrast(palette.accent, palette.surface), greaterThan(4.5));
    }
  });

  test('every accent is readable in light, dark and black', () {
    double contrast(Color a, Color b) {
      final l1 = a.computeLuminance();
      final l2 = b.computeLuminance();
      return (l1 > l2 ? l1 + .05 : l2 + .05) / (l1 > l2 ? l2 + .05 : l1 + .05);
    }

    for (final accent in PortaAccent.values) {
      for (final brightness in Brightness.values) {
        for (final black in [false, true]) {
          final look = (accent: accent, black: black);
          final theme = portaTheme(brightness, look);
          final palette = theme.extension<PortaPalette>()!;
          final colors = theme.colorScheme;
          final name = '${accent.name} ${brightness.name} black=$black';
          expect(colors.primary, accent.of(brightness), reason: name);
          for (final behind in [
            palette.background,
            palette.surface,
            palette.raised,
          ]) {
            expect(
              contrast(palette.text, behind),
              greaterThan(7),
              reason: name,
            );
            expect(
              contrast(palette.muted, behind),
              greaterThan(4.5),
              reason: name,
            );
            expect(
              contrast(palette.accent, behind),
              greaterThan(4.5),
              reason: name,
            );
          }
          expect(
            contrast(colors.onPrimary, colors.primary),
            greaterThan(4.5),
            reason: name,
          );
          expect(
            contrast(colors.onPrimaryContainer, colors.primaryContainer),
            greaterThan(4.5),
            reason: name,
          );
        }
      }
      // The video player writes dark ink on the accent, over the picture.
      expect(
        contrast(const Color(0xFF241308), accent.dark),
        greaterThan(4.5),
        reason: accent.name,
      );
    }
  });

  test('the default look is the BRISK palette, and black is only for dark', () {
    for (final brightness in Brightness.values) {
      final base = brightness == Brightness.dark
          ? PortaPalette.dark
          : PortaPalette.light;
      final chosen = portaTheme(brightness).extension<PortaPalette>()!;
      expect(
        [chosen.background, chosen.surface, chosen.raised, chosen.accent],
        [base.background, base.surface, base.raised, base.accent],
      );
    }
    const black = (accent: PortaAccent.ember, black: true);
    expect(
      portaTheme(Brightness.dark, black).scaffoldBackgroundColor,
      const Color(0xFF000000),
    );
    expect(
      portaTheme(Brightness.light, black).scaffoldBackgroundColor,
      PortaPalette.light.background,
    );
  });

  test('no screen names the ember accent itself', () {
    // A screen that does would ignore the accent chosen in Appearance.
    final offenders = [
      for (final file in Directory('lib').listSync(recursive: true))
        if (file is File &&
            file.path.endsWith('.dart') &&
            !file.path.endsWith('porta_theme.dart') &&
            file.readAsStringSync().contains(RegExp(r'\bportaEmber\b')))
          file.path,
    ];
    expect(offenders, isEmpty);
  });

  test('the version shown in About matches pubspec.yaml', () {
    final line = File('pubspec.yaml')
        .readAsLinesSync()
        .firstWhere((line) => line.startsWith('version:'));
    expect(line, 'version: $portaVersion+$portaBuildNumber');
  });

  test('a release shows About the build number it was built with', () {
    final workflow = File('.github/workflows/release.yml').readAsStringSync();
    expect(workflow, contains(r'--build-number="$GITHUB_RUN_NUMBER"'));
    expect(
      workflow,
      contains(r'--dart-define=PORTA_BUILD="$GITHUB_RUN_NUMBER"'),
    );
  });

  test('bundled fonts and their licenses are declared', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    expect(pubspec, contains('assets/fonts/Inter.ttf'));
    expect(pubspec, contains('assets/fonts/PlusJakartaSans.ttf'));
    expect(pubspec, contains('assets/fonts/Inter-OFL.txt'));
    expect(rootBundleHasLicenses(), isTrue);
  });
}

bool rootBundleHasLicenses() =>
    File('assets/fonts/Inter-OFL.txt').existsSync() &&
    File('assets/fonts/PlusJakartaSans-OFL.txt').existsSync();
