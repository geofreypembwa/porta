import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/app/porta_app.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/images/domain/image_item.dart';
import 'package:porta/shared/cover_card.dart';
import 'package:porta/shared/picture_timeline.dart';
import 'package:porta/features/library/local_library.dart';
import 'package:porta/shared/brisk_library.dart';
import 'package:porta/features/home/premium_dock.dart';

void main() {
  testWidgets('all four libraries share the phone shell and section controls', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 760);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(PortaApp(pickFile: () async => null));
    await tester.pumpAndSettle();

    for (final (title, firstSection) in const [
      ('Images', 'All images'),
      ('Videos', 'Videos'),
      ('Audio', 'Tracks'),
      ('Documents', 'All'),
    ]) {
      final entry = find.text(title).first;
      await tester.ensureVisible(entry);
      await tester.tap(entry);
      await tester.pumpAndSettle();

      final header = tester.widget<BriskLibraryHeader>(
        find.byType(BriskLibraryHeader),
      );
      expect(header.title, title);
      expect(header.tabs.first, firstSection);
      expect(header.tabs.last, 'Folders');
      // Library workspaces are focused activities: no second dock.
      expect(find.byType(PremiumDock), findsNothing);
      expect(find.byTooltip('Search ${title.toLowerCase()}'), findsOneWidget);

      await tester.tap(find.widgetWithText(OutlinedButton, 'Explore'));
      await tester.pumpAndSettle();
      expect(find.text('Explore ${title.toLowerCase()}'), findsOneWidget);
      await tester.tap(find.widgetWithText(OutlinedButton, 'Library'));
      await tester.pumpAndSettle();
      expect(find.byType(BriskLibraryHeader).hitTestable(), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(PremiumDock), findsOneWidget);
      expect(find.text('Open a file'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets(
    'Images has real list, grid, Favorites, folder and search views',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 900);
      addTearDown(tester.view.reset);
      final library = LocalLibrary();
      final fixture = File('test/fixtures/images/sample.png').absolute;
      await library.toggleFavorite(
        LibraryFile(fixture.uri, FileDetails(name: 'sample.png')),
      );
      await tester.pumpWidget(
        PortaApp(library: library, pickFile: () async => null),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Images').first);
      // Images looks whether the file is still there, which is real disk work.
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.pumpAndSettle();

      // Pictures start as a grid without names.
      expect(find.byType(PictureTimeline<ImageItem>), findsOneWidget);
      expect(find.text('sample.png'), findsNothing);
      expect(find.byType(PremiumDock), findsNothing);
      expect(find.text('Browse'), findsOneWidget);
      await tester.tap(find.byTooltip('View'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('List'));
      await tester.pumpAndSettle();
      expect(find.byType(PictureTimeline<ImageItem>), findsNothing);
      expect(find.text('sample.png'), findsOneWidget);
      await tester.tap(find.byTooltip('Images settings'));
      await tester.pumpAndSettle();
      expect(find.text('Reset sort and view choices'), findsOneWidget);
      await tester.tap(find.text('Reset sort and view choices'));
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(PictureTimeline<ImageItem>), findsOneWidget);
      await tester.tap(find.byTooltip('View'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('List'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ActionChip, 'Favorites'));
      await tester.pumpAndSettle();
      expect(find.text('Favorite images'), findsOneWidget);
      expect(find.text('sample.png'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(Tab, 'Folders'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(CoverCard, 'images'));
      await tester.pumpAndSettle();
      expect(find.text('sample.png'), findsOneWidget);
      await tester.tap(find.text('Search this folder'));
      await tester.pumpAndSettle();
      expect(find.text('Search all'), findsOneWidget);
      final field = find.byType(TextField);
      await tester.enterText(field, 'sample');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilterChip, 'WEBP'));
      await tester.pumpAndSettle();
      expect(find.text('sample.png'), findsNothing);
      await tester.tap(find.widgetWithText(FilterChip, 'PNG'));
      await tester.pumpAndSettle();
      expect(find.text('sample.png'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('desktop Ctrl+K opens a library search', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 900);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(PortaApp(pickFile: () async => null));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Documents').first);
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
  });
}
