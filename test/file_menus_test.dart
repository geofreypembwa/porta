import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/app/porta_theme.dart';
import 'package:porta/features/audio/audio_services.dart';
import 'package:porta/features/audio/domain/audio_track.dart';
import 'package:porta/features/audio/presentation/audio_common.dart';
import 'package:porta/features/audio/presentation/more_options_sheet.dart';
import 'package:porta/features/audio/presentation/track_file_actions.dart';
import 'package:porta/features/bin/bin.dart';
import 'package:porta/features/documents/document_services.dart';
import 'package:porta/features/documents/domain/document_item.dart';
import 'package:porta/features/documents/presentation/document_list_view.dart';
import 'package:porta/features/files/file_action_list.dart';
import 'package:porta/features/files/file_actions.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/files/file_printing.dart';
import 'package:porta/features/files/file_sharing.dart';
import 'package:porta/features/haven/haven.dart';
import 'package:porta/features/haven/haven_lock.dart';
import 'package:porta/features/haven/haven_scope.dart';
import 'package:porta/features/images/image_services.dart';
import 'package:porta/features/images/image_viewer_screen.dart';
import 'package:porta/features/library/local_library.dart';
import 'package:porta/features/video/domain/video_item.dart';
import 'package:porta/features/video/presentation/video_list_view.dart';
import 'package:porta/features/video/presentation/video_workspace.dart';
import 'package:porta/features/video/video_services.dart';

import 'support/fake_haven_files.dart';
import 'support/fake_haven_keys.dart';

/// The file menus of every section offer the same actions, in the same words,
/// with the same icons and in the same order (ADR-010).
void main() {
  late Directory root;
  late LocalLibrary library;
  late AudioServices audio;
  late VideoServices video;
  late DocumentServices documents;
  late ImageServices images;

  setUp(() {
    root = Directory.systemTemp.createTempSync('porta-menus-');
    debugShareAvailable = true;
    library = LocalLibrary();
    audio = AudioServices.inMemory()..library(library: library);
    video = VideoServices.inMemory()..library(library: library);
    documents = DocumentServices.inMemory()..library(library: library);
    images = ImageServices.inMemory()..library(library: library);
  });
  tearDown(() {
    debugShareAvailable = null;
    root.deleteSync(recursive: true);
  });

  LibraryFile make(String name, [String folder = 'from']) {
    final file = File('${root.path}/$folder/$name')
      ..createSync(recursive: true)
      ..writeAsStringSync('content of $name');
    return LibraryFile(file.uri, FileDetails(name: name, byteLength: 16));
  }

  AudioTrack song(LibraryFile file) =>
      AudioTrack.fromLibraryFile(file).folder != null
      ? AudioTrack.fromLibraryFile(file)
      : AudioTrack(
          reference: file.reference,
          details: file.details,
          folder: '${root.path}/from',
        );
  VideoItem film(LibraryFile file) => VideoItem(
    reference: file.reference,
    details: file.details,
    folder: '${root.path}/from',
  );
  DocumentItem paper(LibraryFile file) => DocumentItem(
    reference: file.reference,
    details: file.details,
    folder: '${root.path}/from',
  );
  FileActionHost browse() => FileActionHost(
    library: library,
    bin: Bin(),
    onOpen: (_) {},
    onLocate: (_) {},
  );

  Future<void> show(
    WidgetTester tester,
    void Function(BuildContext context) open,
  ) async {
    tester.view
      ..physicalSize = const Size(412, 2600)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final lock = HavenLock(keys: FakeHavenKeys());
    await tester.pumpWidget(
      HavenScope(
        haven: Haven(lock: lock, files: FakeHavenFiles()),
        child: AudioScope(
          services: audio,
          child: VideoScope(
            services: video,
            child: DocumentScope(
              services: documents,
              child: ImageScope(
                services: images,
                child: MaterialApp(
                  theme: portaTheme(Brightness.dark),
                  home: Builder(
                    builder: (context) => Scaffold(
                      body: TextButton(
                        onPressed: () => open(context),
                        child: const Text('go'),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
  }

  /// Real file work only finishes outside the test's own clock.
  Future<void> until(WidgetTester tester, bool Function() done) async {
    for (var i = 0; !done() && i < 120; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(done(), isTrue);
  }

  /// The shared rows on screen, from top to bottom, as words.
  List<String> rows(WidgetTester tester) {
    final found = <String>[];
    for (final tile in tester.widgetList<ListTile>(find.byType(ListTile))) {
      final key = tile.key;
      if (key is! ValueKey<FileAction>) continue;
      expect((tile.leading! as Icon).icon, key.value.icon);
      expect(tile.enabled, isTrue, reason: 'left out rather than greyed');
      found.add((tile.title! as Text).data!);
    }
    return found;
  }

  /// No other row repeats a shared action in its own words.
  void nothingElse(WidgetTester tester) {
    const own = [
      'Details',
      'Rename',
      'Delete',
      'Add to favorites',
      'Document information',
      'Video information',
      'Choose or create a collection',
    ];
    for (final words in own) {
      expect(find.text(words), findsNothing);
    }
  }

  const media = [
    'Add to Favorites',
    'Add to playlist',
    'Share',
    'Open with…',
    'Copy to…',
    'Move to…',
    'Rename file',
    'Locate in storage',
    'File information',
    'Move to Haven',
    'Delete…',
  ];
  final printing = [if (canPrintFiles) 'Print'];
  final general = [
    'Add to Favorites',
    'Add to a collection',
    'Share',
    'Open with…',
    ...printing,
    'PDF tools…',
    ...media.skip(4),
  ];

  final menus =
      <
        String,
        (String, List<String>, void Function(BuildContext, LibraryFile))
      >{
        'songs': (
          'a.mp3',
          media,
          (context, file) => showTrackActions(context, song(file)),
        ),
        'Now Playing': (
          'a.mp3',
          media,
          (context, file) => showModalBottomSheet<void>(
            context: context,
            isScrollControlled: true,
            builder: (sheet) => MoreOptionsSheet(
              audio: audio,
              track: song(file),
              host: context,
              onClose: () => Navigator.pop(sheet),
            ),
          ),
        ),
        'videos': (
          'a.mp4',
          media,
          (context, file) => showVideoActions(context, film(file)),
        ),
        'documents': (
          'a.pdf',
          general,
          (context, file) =>
              showDocumentActions(context, paper(file), onOpen: (_) {}),
        ),
        'Browse and Recent': (
          'a.pdf',
          general,
          (context, file) => showFileActions(context, file, browse()),
        ),
      };

  for (final MapEntry(key: name, value: (file, expected, open))
      in menus.entries) {
    testWidgets('the menu of $name follows the shared list', (tester) async {
      await show(tester, (context) => open(context, make(file)));
      expect(rows(tester), expected);
      nothingElse(tester);
    });

    testWidgets('$name leave out what a file from the picker cannot do', (
      tester,
    ) async {
      final picked = LibraryFile(
        Uri.parse('content://provider/1'),
        FileDetails(name: file, byteLength: 16),
      );
      await show(tester, (context) => open(context, picked));
      final shown = rows(tester);
      expect(shown, containsAll(['Share', 'Open with…', 'File information']));
      for (final change in [
        'Copy to…',
        'Move to…',
        'Rename file',
        'Move to Haven',
        'Delete…',
      ]) {
        expect(shown, isNot(contains(change)));
      }
    });
  }

  const several = [
    'Add to Favorites',
    'Remove from Favorites',
    'Add to playlist',
    'Share',
    'Copy to…',
    'Move to…',
    'Move to Haven',
    'Delete…',
  ];

  testWidgets('selected songs and videos offer the same', (tester) async {
    final files = [make('a.mp3'), make('b.mp3')];
    late BuildContext context;
    await show(tester, (inner) => context = inner);
    List<String> words(FileActions actions) => [
      for (final entry in inOrder(actions)) entry.key.label,
    ];
    expect(
      words(
        trackFileActions(context, files.map(song).toList(), selection: true),
      ),
      several,
    );
    expect(
      words(
        videoFileActions(context, files.map(film).toList(), selection: true),
      ),
      several,
    );
  });

  testWidgets('a selection says how many PORTA can change', (tester) async {
    final files = [
      make('a.pdf'),
      LibraryFile(
        Uri.parse('content://provider/1'),
        const FileDetails(name: 'b.pdf'),
      ),
    ];
    await show(tester, (context) => showBatchActions(context, files, browse()));
    expect(rows(tester), [
      for (final word in several)
        word == 'Add to playlist' ? 'Add to a collection' : word,
    ]);
    expect(
      find.text('PORTA can copy, move or delete 1 of them.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Add to Favorites'));
    await tester.pumpAndSettle();
    await until(
      tester,
      () => find.text('Added to Favorites.').evaluate().isNotEmpty,
    );
    expect(library.favorites, hasLength(2));
  });

  testWidgets('a video is renamed, keeps its type and its place', (
    tester,
  ) async {
    final file = make('a.mp4');
    await tester.runAsync(
      () => video.store.savePosition(
        file.reference,
        const Duration(minutes: 5),
        const Duration(minutes: 50),
      ),
    );
    await show(tester, (context) => showVideoActions(context, film(file)));
    await tester.tap(find.text('Rename file'));
    await tester.pumpAndSettle();
    final field = tester.widget<TextField>(find.byType(TextField)).controller!;
    expect(field.text, 'a.mp4');
    expect(field.selection.textInside(field.text), 'a');
    await tester.enterText(find.byType(TextField), 'Trip feat.Ana');
    await tester.tap(find.widgetWithText(FilledButton, 'Rename'));
    await until(
      tester,
      () => find.text('Renamed to Trip feat.Ana.mp4.').evaluate().isNotEmpty,
    );
    final moved = Uri.file('${root.path}/from/Trip feat.Ana.mp4');
    expect(File.fromUri(moved).existsSync(), isTrue);
    expect(video.store.position(moved)?.position, const Duration(minutes: 5));
  });

  testWidgets('Locate in storage opens the folder of a video', (tester) async {
    await show(
      tester,
      (context) => showVideoActions(context, film(make('a.mp4'))),
    );
    await tester.tap(find.text('Locate in storage'));
    await until(
      tester,
      () => find.byType(VideoWorkspaceScreen).evaluate().isNotEmpty,
    );
    expect(video.workspace, VideoWorkspace.explore);
    expect(video.exploreFolder, '${root.path}/from');
  });

  testWidgets('the picture viewer renames and moves what it shows', (
    tester,
  ) async {
    final file = make('one.jpg');
    make('other.jpg', 'to');
    unawaited(library.toggleFavorite(make('other.jpg', 'to')));
    await show(
      tester,
      (context) => Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => ImageViewerScreen.browse(
            gallery: ImageGallery([file, make('two.jpg')], 0),
            // Pages without decoding, which a widget test cannot wait for.
            otherPage: (
              file, {
              required current,
              required controls,
              required onTap,
            }) => const SizedBox.expand(),
          ),
        ),
      ),
    );
    Future<void> choose(String label) async {
      await tester.tap(find.byTooltip('More options'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    await tester.tap(find.byTooltip('More options'));
    await tester.pumpAndSettle();
    expect(
      [
        for (final item in tester.widgetList<PopupMenuItem<VoidCallback>>(
          find.byType(PopupMenuItem<VoidCallback>),
        ))
          (item.child! as Text).data,
      ],
      [
        'Add to a collection',
        'Open with…',
        ...printing,
        'Copy to…',
        'Move to…',
        'Rename file',
        'Move to Haven',
        // The viewer's own, below the shared ones.
        'Slideshow',
      ],
    );
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();

    await choose('Rename file');
    await tester.enterText(find.byType(TextField), 'beach');
    await tester.tap(find.widgetWithText(FilledButton, 'Rename'));
    await until(
      tester,
      () => find.text('Renamed to beach.jpg.').evaluate().isNotEmpty,
    );
    expect(find.text('beach.jpg'), findsOneWidget);
    // The message covers the bar for a few seconds.
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(seconds: 5));
    }
    await tester.pumpAndSettle();

    await choose('Move to…');
    await tester.tap(find.byKey(ValueKey('destination-${root.path}/to')));
    await until(tester, () => File('${root.path}/to/beach.jpg').existsSync());
    await until(tester, () => find.text('Moved to to.').evaluate().isNotEmpty);
    expect(find.text('beach.jpg'), findsOneWidget);
    expect(find.textContaining('1 of 2'), findsOneWidget);
  });

  test('a new name keeps the type unless another is typed', () {
    expect(nameToUse('a.txt', 'b'), 'b.txt');
    expect(nameToUse('a.txt', ' b.TXT '), 'b.TXT');
    expect(nameToUse('a.txt', 'b.md'), 'b.md');
    expect(nameToUse('a.mp3', 'Track 1.5'), 'Track 1.5.mp3');
    expect(nameToUse('a.mp3', 'Mr. Smith'), 'Mr. Smith.mp3');
    expect(nameToUse('a.mp3', 'x feat.Ana', keepsType: true), 'x feat.Ana.mp3');
    expect(nameToUse('README', 'NOTES'), 'NOTES');
    expect(nameToUse('a.txt', ''), '');
  });
}
