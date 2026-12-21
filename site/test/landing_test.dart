import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta_site/main.dart';
import 'package:porta_site/reveal.dart';
import 'package:porta_site/site_theme.dart';
import 'package:url_launcher/link.dart';

void main() {
  Future<void> open(
    WidgetTester tester, {
    Size size = const Size(1280, 900),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const PortaSite());
    await tester.pump(const Duration(seconds: 2));
  }

  testWidgets('shows the tagline, the promise and a download link', (
    tester,
  ) async {
    await open(tester);
    expect(find.textContaining('Everything you keep,'), findsOneWidget);
    expect(find.textContaining('no tracking'), findsOneWidget);
    expect(find.text('Download for Android'), findsWidgets);
    final links = tester.widgetList<Link>(find.byType(Link));
    expect(
      links.map((l) => l.uri.toString()),
      contains('https://github.com/geofreypembwa/porta/releases/latest'),
    );
    // Every link goes to the project's own GitHub page.
    for (final link in links) {
      expect(
        '${link.uri}',
        startsWith('https://github.com/geofreypembwa/porta'),
      );
      expect(link.target, LinkTarget.blank);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('works on a phone-sized window without overflow', (tester) async {
    await open(tester, size: const Size(390, 844));
    expect(find.textContaining('Everything you keep'), findsOneWidget);
    await tester.drag(
      find.byType(SingleChildScrollView),
      const Offset(0, -6000),
    );
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('Get PORTA'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the theme button switches between light and dark', (
    tester,
  ) async {
    await open(tester);
    Brightness now() =>
        Theme.of(tester.element(find.text('PORTA').first)).brightness;
    final before = now();
    await tester.tap(
      find.byTooltip(before == Brightness.dark ? 'Light theme' : 'Dark theme'),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(now(), isNot(before));
  });

  testWidgets('sections below the fold fade in as they are reached', (
    tester,
  ) async {
    await open(tester);
    double opacityOf(String text) {
      final reveal = find.ancestor(
        of: find.text(text),
        matching: find.byType(AnimatedOpacity),
      );
      return tester.widget<AnimatedOpacity>(reveal.first).opacity;
    }

    expect(opacityOf('Get PORTA'), 0);
    await tester.drag(
      find.byType(SingleChildScrollView),
      const Offset(0, -6000),
    );
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(seconds: 2));
    expect(opacityOf('Get PORTA'), 1);
  });

  testWidgets('with reduced motion nothing waits to appear', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await tester.pumpWidget(const PortaSite());
    await tester.pump();
    expect(find.byType(Reveal), findsWidgets);
    expect(
      find.descendant(
        of: find.byType(Reveal),
        matching: find.byType(AnimatedSlide),
      ),
      findsNothing,
    );
    expect(find.text('Get PORTA'), findsOneWidget);
  });

  for (final width in [320.0, 360.0, 390.0, 600.0, 900.0]) {
    testWidgets('no overflow at ${width.toInt()} px wide', (tester) async {
      await open(tester, size: Size(width, 800));
      await tester.drag(
        find.byType(SingleChildScrollView),
        const Offset(0, -9000),
      );
      await tester.pump(const Duration(seconds: 2));
      expect(tester.takeException(), isNull);
    });
  }

  test('the page uses exactly the app\'s palette', () {
    final app = File('../lib/app/porta_theme.dart').readAsStringSync();
    for (final color in [
      for (final p in [SitePalette.dark, SitePalette.light]) ...[
        p.background,
        p.surface,
        p.raised,
        p.text,
        p.muted,
        p.accent,
        p.border,
      ],
    ]) {
      final hex = color.toARGB32().toRadixString(16).toUpperCase();
      expect(
        app,
        contains('0x$hex'),
        reason: 'palette colour 0x$hex is not in the app',
      );
    }
  });

  test('the page asks nothing from other sites', () {
    final html = File('web/index.html').readAsStringSync();
    final urls = RegExp(r'''(?:src|href)\s*=\s*["'](https?://[^"']+)''')
        .allMatches(html)
        .map((m) => m[1]!);
    expect(
      urls,
      everyElement(startsWith('https://github.com/geofreypembwa/porta')),
    );
    expect(html, isNot(contains('googleapis')));
    expect(html, isNot(contains('gstatic')));
  });
}
