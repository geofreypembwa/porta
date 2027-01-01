import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/features/audio/playback/audio_controller.dart';
import 'package:porta/features/audio/domain/audio_track.dart';
import 'package:porta/features/audio/data/audio_store.dart';
import 'package:porta/features/audio/audio_services.dart';
import 'package:porta/app/porta_app.dart';
import 'package:porta/app/porta_theme.dart';
import 'package:porta/features/home/home_page.dart';
import 'package:porta/features/home/premium_dock.dart';
import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/library/library_view.dart';
import 'package:porta/features/library/local_library.dart';

import 'support/fake_audio.dart';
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

  testWidgets('premium dock stays on Home and yields space in other tabs', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 520);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(PortaApp(pickFile: () async => null));
    await tester.pumpAndSettle();

    PremiumDock dock() => tester.widget(find.byType(PremiumDock));
    expect(dock().visible, isTrue);

    await tester.tap(find.text('Browse'));
    await tester.pumpAndSettle();
    await tester.fling(
      find.byType(SingleChildScrollView).first,
      const Offset(0, -420),
      1200,
    );
    await tester.pump();
    expect(dock().visible, isFalse);

    await tester.fling(
      find.byType(SingleChildScrollView).first,
      const Offset(0, 240),
      1200,
    );
    await tester.pump();
    expect(dock().visible, isTrue);

    await tester.tap(find.text('Home'));
    await tester.pumpAndSettle();
    await tester.fling(
      find.byType(SingleChildScrollView).first,
      const Offset(0, -420),
      1200,
    );
    await tester.pump();
    expect(dock().visible, isTrue);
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
      final collections = homeText('Your files');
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
            matching: find.widgetWithText(TextButton, 'All collections'),
          )
          .last;
      await tester.ensureVisible(viewAll);
      await tester.tap(viewAll);
      await tester.pumpAndSettle();
      // A wide window names it in the sidebar too.
      expect(find.widgetWithText(AppBar, 'My collections'), findsOneWidget);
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
    'opens a file no viewer claims on its own screen, not a Home panel',
    (tester) async {
      await tester.pumpWidget(
        PortaApp(
          pickFile: () async => memorySelection('Lecture.DOC', const [
            0xd0,
            0xcf,
            0x11,
            0xe0,
          ], byteLength: 2048),
        ),
      );
      await tester.tap(find.text('Open a file'));
      await tester.pumpAndSettle();

      expect(find.text('Lecture.DOC'), findsOneWidget);
      expect(find.textContaining('2.0 KB'), findsOneWidget);
      expect(find.textContaining('Preview unavailable'), findsOneWidget);

      await tester.pageBack();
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
    await tester.scrollUntilVisible(find.text('History & data'), 200);
    expect(find.text('History & data'), findsOneWidget);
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
    expect(find.text('YOUR FILES'), findsOneWidget);
    expect(find.text('Explore your library'), findsOneWidget);
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Appearance'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dark'));
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(
      Theme.of(tester.element(find.text('Appearance'))).brightness,
      Brightness.dark,
    );
    await tester.tap(find.text('Appearance'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Light'));
    await tester.pumpAndSettle();
    await tester.pageBack();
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
    await tester.ensureVisible(find.text('Get started'));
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

  for (final (name, selection, message, opens)
      in <(String, SelectedFile?, String, bool)>[
        (
          'unsupported',
          memorySelection('unknown.bin', [1, 2, 3]),
          'Unsupported file type',
          true,
        ),
        (
          'unreadable',
          const SelectedFile(
            details: FileDetails(name: 'missing.pdf'),
            access: _UnreadableFile(),
          ),
          'This file could not be read',
          false,
        ),
        (
          'invalid PDF header',
          memorySelection('corrupt.pdf', [1, 2, 3]),
          'This file does not have a recognizable PDF header',
          true,
        ),
      ]) {
    testWidgets('Browse reports $name on the current tab', (tester) async {
      await tester.pumpWidget(PortaApp(pickFile: () async => selection));
      await tester.tap(find.text('Browse'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open a file'));
      await tester.pumpAndSettle();

      expect(find.textContaining(message), findsOneWidget);
      // A file that can be read opens; one that cannot says so where you are.
      expect(find.text('Details'), opens ? findsNothing : findsOneWidget);
      expect(find.text('File information'), findsNothing);
      if (opens) {
        await tester.pageBack();
        await tester.pumpAndSettle();
      }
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
    expect(
      tester.widget<PremiumDock>(find.byType(PremiumDock)).visible,
      isTrue,
    );

    await tester.drag(
      find.byType(SingleChildScrollView),
      const Offset(0, -160),
    );
    await tester.pumpAndSettle();
    expect(
      tester.widget<PremiumDock>(find.byType(PremiumDock)).visible,
      isFalse,
    );

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(
      tester.widget<PremiumDock>(find.byType(PremiumDock)).visible,
      isTrue,
    );
  });

  testWidgets('the dock stays while a mini player shows', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 500);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final store = AudioStore();
    final audio = AudioServices(
      store: store,
      controller: AudioController(
        store: store,
        open: (track) async => null,
        createPlayer: FakePlayer.new,
      ),
    );
    addTearDown(audio.controller.dispose);
    await tester.pumpWidget(PortaApp(pickFile: () async => null, audio: audio));
    await tester.tap(find.text('Browse'));
    await tester.pumpAndSettle();
    bool visible() =>
        tester.widget<PremiumDock>(find.byType(PremiumDock)).visible;
    Future<void> scroll() async {
      await tester.drag(
        find.byType(SingleChildScrollView),
        const Offset(0, -160),
      );
      await tester.pumpAndSettle();
    }

    await scroll();
    expect(visible(), isFalse);
    audio.controller.restore(
      [
        AudioTrack(
          reference: Uri.file('/music/a.mp3'),
          details: const FileDetails(name: 'a.mp3'),
        ),
      ],
      index: 0,
      position: Duration.zero,
    );
    await tester.pumpAndSettle();
    expect(visible(), isTrue);
    await scroll();
    expect(visible(), isTrue);
  });

  testWidgets('a deleted file in Recent can be taken off the list', (
    tester,
  ) async {
    final library = LocalLibrary();
    addTearDown(library.dispose);
    await library.record(
      LibraryFile(
        Uri.file('/nowhere/gone.pdf'),
        const FileDetails(name: 'gone.pdf'),
      ),
    );
    await tester.pumpWidget(
      PortaApp(pickFile: () async => null, library: library),
    );
    await tester.tap(find.text('Recent'));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.text('gone.pdf').first);
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pumpAndSettle();
    expect(find.text('This file cannot be opened right now.'), findsOneWidget);
    // The message sits above the floating navigation.
    expect(
      tester.getBottomLeft(find.byType(SnackBarAction)).dy,
      lessThan(tester.getTopLeft(find.byType(PremiumDock)).dy + 16),
    );
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    expect(library.recent, isEmpty);
  });
}

class _UnreadableFile implements FileAccess {
  const _UnreadableFile();

  @override
  Future<Uint8List> readAll({required int maxBytes}) =>
      throw const FileReadException(FileReadFailure.inaccessible);

  @override
  Future<Uint8List> readPrefix(int length) =>
      throw const FileReadException(FileReadFailure.inaccessible);
}
