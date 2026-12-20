import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/app/porta_app.dart';
import 'package:porta/features/home/porta_sidebar.dart';
import 'package:porta/features/home/premium_dock.dart';
import 'package:porta/shared/brisk_library.dart';

/// Home and the four libraries on phone-landscape screens: nothing may
/// overflow or hide its controls, and every screen can be left again.
void main() {
  for (final size in const [Size(1070, 494), Size(892, 412), Size(740, 360)]) {
    group('landscape ${size.width.round()}x${size.height.round()}', () {
      Future<void> start(WidgetTester tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(PortaApp(pickFile: () async => null));
        await tester.pumpAndSettle();
      }

      // A phone opens a library from Home's cards.
      Future<void> open(WidgetTester tester, String title) async {
        final entry = find.text(title).first;
        await tester.ensureVisible(entry);
        await tester.tap(entry);
        await tester.pumpAndSettle();
      }

      testWidgets('Home fits and scrolls to its end', (tester) async {
        await start(tester);
        expect(tester.takeException(), isNull);
        expect(find.text('Open a file'), findsOneWidget);
        final scrollable = find.byType(Scrollable).first;
        await tester.drag(scrollable, const Offset(0, -2000));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });

      for (final (title, firstSection) in const [
        ('Images', 'All images'),
        ('Videos', 'Videos'),
        ('Audio', 'Tracks'),
        ('Documents', 'All'),
      ]) {
        testWidgets('$title opens, shows its controls and its Explore view', (
          tester,
        ) async {
          await start(tester);
          await open(tester, title);
          expect(tester.takeException(), isNull, reason: '$title workspace');
          final header = tester.widget<BriskLibraryHeader>(
            find.byType(BriskLibraryHeader),
          );
          expect(header.tabs.first, firstSection);

          // The search entry is reachable at this size.
          expect(
            find
                    .byTooltip('Search ${title.toLowerCase()}')
                    .evaluate()
                    .isNotEmpty ||
                find
                    .textContaining('Search ${title.toLowerCase()}')
                    .evaluate()
                    .isNotEmpty,
            isTrue,
            reason: '$title search button',
          );

          await tester.tap(find.widgetWithText(OutlinedButton, 'Explore'));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: '$title Explore');
          await tester.tap(find.widgetWithText(OutlinedButton, 'Library'));
          await tester.pumpAndSettle();
          expect(
            tester.takeException(),
            isNull,
            reason: '$title back to library',
          );
          await tester.pageBack();
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(
            find.text('Open a file'),
            findsOneWidget,
            reason: 'back on Home',
          );
        });
      }
    });
  }

  // The navigation of a phone held sideways, and of a desktop-sized window.
  for (final size in const [Size(1070, 494), Size(892, 412), Size(740, 360)]) {
    testWidgets(
      'a phone held sideways at ${size.width.round()}x${size.height.round()} '
      'has a slim rail on Home and nothing inside a library',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(PortaApp(pickFile: () async => null));
        await tester.pumpAndSettle();
        expect(find.byType(PortaSidebar), findsNothing);
        expect(find.byType(PremiumDock), findsNothing);
        final rail = find.byType(NavigationRail);
        expect(rail, findsOneWidget);
        expect(tester.getSize(rail).width, lessThanOrEqualTo(110));
        for (final icon in [
          Icons.home,
          Icons.folder_outlined,
          Icons.schedule_outlined,
          Icons.more_horiz,
        ]) {
          expect(
            find.descendant(of: rail, matching: find.byIcon(icon)),
            findsOneWidget,
            reason: '$icon',
          );
        }
        // The rail's places work: More opens the phone's More page, Home
        // returns.
        await tester.tap(
          find.descendant(of: rail, matching: find.byIcon(Icons.more_horiz)),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.tap(
          find.descendant(of: rail, matching: find.byIcon(Icons.home_outlined)),
        );
        await tester.pumpAndSettle();
        expect(find.text('Open a file'), findsOneWidget);

        // Inside a library there is no rail and no sidebar: Back leaves.
        final audio = find.text('Audio').first;
        await tester.ensureVisible(audio);
        await tester.tap(audio);
        await tester.pumpAndSettle();
        expect(find.byType(NavigationRail), findsNothing);
        expect(find.byType(PortaSidebar), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final size in const [Size(1280, 800), Size(900, 640)]) {
    testWidgets(
      'a desktop-sized window at ${size.width.round()}x${size.height.round()} '
      'keeps the full sidebar, on Home and inside a library',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(PortaApp(pickFile: () async => null));
        await tester.pumpAndSettle();
        expect(find.byType(PortaSidebar), findsOneWidget);
        expect(find.byType(NavigationRail), findsNothing);
        final item = find.descendant(
          of: find.byType(PortaSidebar),
          matching: find.widgetWithText(ListTile, 'Audio'),
        );
        await tester.ensureVisible(item);
        await tester.tap(item);
        await tester.pumpAndSettle();
        expect(find.byType(PortaSidebar), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
