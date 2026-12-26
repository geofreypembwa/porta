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
