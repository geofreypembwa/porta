import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/app/porta_app.dart';
import 'package:porta/app/porta_theme.dart';
import 'package:porta/features/home/home_page.dart';
import 'package:porta/features/home/premium_dock.dart';
import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/library/library_view.dart';
import 'package:porta/features/library/local_library.dart';
import 'package:porta/shared/bottom_chrome.dart';

import 'support/test_file_access.dart';

void main() {
  testWidgets('renders a narrow home with four category destinations', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 680);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(PortaApp(pickFile: () async => null));
    expect(find.text('PORTA'), findsOneWidget);
    expect(
      find.textContaining('In focus.', findRichText: true),
      findsOneWidget,
    );
    for (final category in LibraryCategory.values) {
      expect(find.text(category.label), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('the dock sits above a tall system navigation bar', (
    tester,
  ) async {
    // Three-button navigation reserves 48 dp at the bottom.
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 780);
    tester.view.padding = const FakeViewPadding(bottom: 48);
    tester.view.viewPadding = const FakeViewPadding(bottom: 48);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(PortaApp(pickFile: () async => null));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: 'no overflow');
    final dock = tester.getRect(find.byType(PremiumDock));
    final home = tester.getRect(find.text('Home').last);
    expect(dock.bottom, 780);
    expect(home.bottom, lessThanOrEqualTo(780 - 48));
  });

  testWidgets('premium dock stays on Home and yields space in other tabs', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 680);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(PortaApp(pickFile: () async => null));
    await tester.pumpAndSettle();

    expect(chromeHidden(tester), 0);

    await tester.tap(find.text('Browse'));
    await tester.pumpAndSettle();
    await tester.fling(
      find.byType(SingleChildScrollView).first,
      const Offset(0, -420),
      1200,
    );
    await tester.pumpAndSettle();
    expect(chromeHidden(tester), 1);

    await tester.fling(
      find.byType(SingleChildScrollView).first,
      const Offset(0, 240),
      1200,
    );
    await tester.pumpAndSettle();
    expect(chromeHidden(tester), 0);

    await tester.tap(find.text('Home'));
    await tester.pumpAndSettle();
    await tester.fling(
      find.byType(SingleChildScrollView).first,
      const Offset(0, -420),
      1200,
    );
    await tester.pumpAndSettle();
    expect(chromeHidden(tester), 0);
  });

  testWidgets('bottom chrome follows the scroll and settles at either end', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 680);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(PortaApp(pickFile: () async => null));
    await tester.tap(find.text('Browse'));
    await tester.pumpAndSettle();
    final scroll = find.byType(SingleChildScrollView).first;

    // A slow partial drag moves the chrome part of the way while the
    // finger is down.
    final gesture = await tester.startGesture(tester.getCenter(scroll));
    await gesture.moveBy(const Offset(0, -20));
    await gesture.moveBy(const Offset(0, -30));
    await tester.pump();
    final partway = chromeHidden(tester);
    expect(partway, greaterThan(0));
    expect(partway, lessThan(1));

    // Releasing settles on the nearer end instead of stopping halfway.
    await gesture.up();
    await tester.pumpAndSettle();
    expect(chromeHidden(tester), anyOf(0, 1));
    expect(tester.takeException(), isNull);
  });

  for (final width in [390.0, 1280.0]) {
    testWidgets('Home groups Collections and Storage after Recent at $width', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 844);
      addTearDown(tester.view.reset);

      final library = LocalLibrary();
      await library.createCollection('Reading');
      await library.createCollection('Reference');
      await library.createCollection('Archive');
      await library.toggleMember(
        'Reading',
        LibraryFile(
          Uri.file('/reading/notes.txt'),
          FileDetails(name: 'notes.txt'),
        ),
      );
      await tester.pumpWidget(
        PortaApp(library: library, pickFile: () async => null),
      );
      await tester.pumpAndSettle();

      Finder homeText(String text) =>
          find.descendant(of: find.byType(HomePage), matching: find.text(text));
      final collections = homeText('Collections');
      final storage = homeText('Storage');
      expect(
        tester.getTopLeft(homeText('Recently opened')).dy,
        lessThan(tester.getTopLeft(collections).dy),
      );
      expect(
        tester.getTopLeft(collections).dy,
        lessThan(tester.getTopLeft(storage).dy),
      );

      Finder cardWith(String row) =>
          find.ancestor(of: homeText(row), matching: find.byType(PortaCard));
      expect(cardWith('Favorites'), findsOneWidget);
      expect(
        find.descendant(
          of: cardWith('Favorites'),
          matching: find.text('1 saved reference'),
        ),
        findsOneWidget,
      );
      expect(homeText('Reference'), findsOneWidget);
      expect(homeText('Archive'), findsNothing);
      expect(
        find.descendant(
          of: cardWith('Internal storage'),
          matching: find.text('Downloads'),
        ),
        findsOneWidget,
      );

      final viewAll = find
          .descendant(
            of: find.byType(HomePage),
            matching: find.widgetWithText(TextButton, 'View all'),
          )
          .last;
      await tester.ensureVisible(viewAll);
      await tester.tap(viewAll);
      await tester.pumpAndSettle();
      expect(find.text('My collections'), findsOneWidget);
      expect(find.text('Archive'), findsOneWidget);

      await tester.pageBack();
      await tester.pumpAndSettle();
      final manage = homeText('Manage storage');
      await tester.ensureVisible(manage);
      await tester.tap(manage);
      await tester.pumpAndSettle();
      expect(find.text('Library & storage'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'opens unsupported file details on demand without adding a Home panel',
    (tester) async {
      SelectedFile? next = memorySelection('Lecture.DOC', const [
        0xd0,
        0xcf,
        0x11,
        0xe0,
      ], byteLength: 2048);
      await tester.pumpWidget(PortaApp(pickFile: () async => next));
      await tester.tap(find.text('Open a file'));
      await tester.pumpAndSettle();

      expect(find.text('Lecture.DOC'), findsNothing);
      expect(find.text('File information'), findsNothing);
      await tester.tap(find.text('Details'));
      await tester.pumpAndSettle();
      expect(find.text('Lecture.DOC'), findsOneWidget);
      expect(find.text('Extension: doc'), findsOneWidget);
      expect(find.text('Size: 2.0 KiB'), findsOneWidget);
      expect(find.text('Category: Office'), findsOneWidget);
      expect(find.textContaining('Preview unavailable'), findsOneWidget);

      next = null;
      await tester.tap(find.text('Choose file'));
      await tester.pumpAndSettle();
      expect(find.text('Lecture.DOC'), findsNothing);
      expect(find.text('File information'), findsNothing);
    },
  );

  testWidgets('explains unsupported files and recovers from a picker error', (
    tester,
  ) async {
    var fail = true;
    await tester.pumpWidget(
      PortaApp(
        pickFile: () async {
          if (fail) throw Exception('internal path should never be displayed');
          return memorySelection('data.unknown', [1, 2, 3]);
        },
      ),
    );
    await tester.tap(find.text('Open a file'));
    await tester.pumpAndSettle();
    expect(
      find.text('Couldn’t open the file picker. Try again.'),
      findsOneWidget,
    );
    expect(find.textContaining('internal path'), findsNothing);

    fail = false;
    await tester.tap(find.text('Open a file'));
    await tester.pumpAndSettle();
    expect(find.text('File information'), findsNothing);
    expect(find.textContaining('Unsupported file type'), findsOneWidget);
    expect(find.textContaining('Try again'), findsNothing);
  });

  testWidgets('BRISK Home fits a narrow phone and opens the More sheet', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 760);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(PortaApp(pickFile: () async => null));
    expect(
      find.textContaining('In focus.', findRichText: true),
      findsOneWidget,
    );
    expect(find.text('Continue where you left off'), findsNothing);
    await tester.tap(find.text('More'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Settings').last);
    await tester.pump();
    await tester.tap(find.text('Settings').last);
    await tester.pumpAndSettle();
    expect(find.text('Appearance'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Privacy & data'), 200);
    expect(find.text('Privacy & data'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop layout switches the rendered theme', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(PortaApp(pickFile: () async => null));

    expect(find.byType(PremiumDock), findsNothing);
    expect(find.text('LIBRARY'), findsOneWidget);
    expect(find.text('SAVED'), findsOneWidget);
    expect(find.text('Explore your library'), findsOneWidget);
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dark'));
    await tester.pumpAndSettle();
    expect(
      Theme.of(tester.element(find.text('Appearance'))).brightness,
      Brightness.dark,
    );
    await tester.tap(find.text('Light'));
    await tester.pumpAndSettle();
    expect(
      Theme.of(tester.element(find.text('Appearance'))).brightness,
      Brightness.light,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('welcome, recent files and filtered search use real app state', (
    tester,
  ) async {
    final library = LocalLibrary(onboarded: false);
    addTearDown(library.dispose);
    await tester.pumpWidget(
      PortaApp(library: library, pickFile: () async => null),
    );
    expect(find.text('Welcome to PORTA'), findsOneWidget);
    await tester.tap(find.text('Get started'));
    await tester.pumpAndSettle();
    expect(library.onboarded, isTrue);
    expect(find.byType(PremiumDock), findsOneWidget);
    await library.record(
      LibraryFile(
        Uri.file('/example/receipt.pdf'),
        const FileDetails(name: 'receipt.pdf'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('receipt.pdf'), findsOneWidget);
    await tester.tap(find.byTooltip('Search your files'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), 'missing');
    await tester.pumpAndSettle();
    expect(find.text('No matching files.'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), 'receipt');
    await tester.pumpAndSettle();
    expect(find.text('receipt.pdf'), findsOneWidget);
  });

  for (final (name, selection, message) in <(String, SelectedFile?, String)>[
    (
      'unsupported',
      memorySelection('unknown.bin', [1, 2, 3]),
      'Unsupported file type',
    ),
    (
      'unreadable',
      const SelectedFile(
        details: FileDetails(name: 'missing.pdf'),
        access: _UnreadableFile(),
      ),
      'This file could not be read',
    ),
    (
      'invalid PDF header',
      memorySelection('corrupt.pdf', [1, 2, 3]),
      'This file does not have a recognizable PDF header',
    ),
  ]) {
    testWidgets('Browse reports $name on the current tab', (tester) async {
      await tester.pumpWidget(PortaApp(pickFile: () async => selection));
      await tester.tap(find.text('Browse'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open a file'));
      await tester.pumpAndSettle();

      expect(find.textContaining(message), findsOneWidget);
      expect(find.text('Choose file'), findsOneWidget);
      expect(find.text('File information'), findsNothing);
      expect(find.text('Browse'), findsWidgets);
    });
  }

  testWidgets(
    'Browse picker errors offer retry and subsequent cancellation is normal',
    (tester) async {
      var calls = 0;
      await tester.pumpWidget(
        PortaApp(
          pickFile: () async {
            if (++calls == 1) {
              throw PlatformException(
                code: 'picker_unavailable',
                message: 'PRIVATE /path',
              );
            }
            return null;
          },
        ),
      );
      await tester.tap(find.text('Browse'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open a file'));
      await tester.pumpAndSettle();
      expect(
        find.text('Couldn’t open the file picker. Try again.'),
        findsOneWidget,
      );
      expect(find.textContaining('PRIVATE'), findsNothing);

      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(calls, 2);
      expect(find.byType(SnackBar), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('dock hides on Browse scroll and restores on Back', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 500);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(PortaApp(pickFile: () async => null));
    await tester.tap(find.text('Browse'));
    await tester.pumpAndSettle();
    expect(chromeHidden(tester), 0);

    await tester.drag(
      find.byType(SingleChildScrollView),
      const Offset(0, -160),
    );
    await tester.pumpAndSettle();
    expect(chromeHidden(tester), 1);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(chromeHidden(tester), 0);
  });
}

/// How far the shared bottom chrome (mini-players and dock) has slid away:
/// 0 when fully shown, 1 when fully hidden.
double chromeHidden(WidgetTester tester) => BottomChromeScope.maybeOf(
  tester.element(find.byType(PremiumDock, skipOffstage: false).first),
)!.hidden;

class _UnreadableFile implements FileAccess {
  const _UnreadableFile();

  @override
  Future<Uint8List> readAll({required int maxBytes}) =>
      throw const FileReadException(FileReadFailure.inaccessible);

  @override
  Future<Uint8List> readPrefix(int length) =>
      throw const FileReadException(FileReadFailure.inaccessible);
}
