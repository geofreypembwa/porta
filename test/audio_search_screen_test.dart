import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/app/porta_theme.dart';
import 'package:porta/features/audio/audio_services.dart';
import 'package:porta/features/audio/data/audio_library.dart';
import 'package:porta/features/audio/data/audio_store.dart';
import 'package:porta/features/audio/domain/audio_track.dart';
import 'package:porta/features/audio/domain/tag_reader.dart';
import 'package:porta/features/audio/playback/audio_controller.dart';
import 'package:porta/features/audio/presentation/audio_search_screen.dart';
import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/library/local_library.dart';

import 'support/fake_audio.dart';
import 'support/test_file_access.dart';

AudioTrack _song(
  String file, {
  required String title,
  String? artist,
  String? album,
  String? genre,
  String folder = '/music/Misc',
  int minutes = 3,
}) => AudioTrack(
  reference: Uri.file('$folder/$file'),
  details: FileDetails(name: file),
  folder: folder,
  duration: Duration(minutes: minutes),
  tags: AudioTags(title: title, artist: artist, album: album, genre: genre),
);

final _catalogue = [
  _song('q.flac', title: 'Quiet', folder: '/music/Sunrise Collection'),
  _song('b.mp3', title: 'Before Sunrise', artist: 'Mira', minutes: 5),
  _song(
    'a.mp3',
    title: 'Sunrise Song',
    artist: 'Kora',
    album: 'Dawn',
    genre: 'Jazz',
    minutes: 4,
  ),
  _song(
    'm.mp3',
    title: 'Morning',
    artist: 'Mira',
    album: 'Sunrise Sessions',
    genre: 'Folk',
    minutes: 2,
  ),
  _song('j.mp3', title: 'Blue Note', artist: 'Kora', genre: 'Jazz'),
];

final _lyricsFiles = <String, String>{};

Future<AudioServices> _services() async {
  final store = AudioStore();
  await store.addMusicFolder('/music');
  final audio = AudioServices(
    store: store,
    controller: AudioController(
      store: store,
      open: (track) async => SelectedFile(
        details: track.details,
        access: TestFileAccess(Uint8List(0)),
        reference: track.reference,
      ),
      createPlayer: FakePlayer.new,
    ),
  );
  final library = AudioLibrary(
    store: store,
    library: LocalLibrary(),
    source: AudioLibrarySource.musicFolders,
    readTags: (path, {artwork = false}) async => ParsedAudio.empty,
    folderExists: (folder) async => true,
    listFolder: (folder) => Stream.fromIterable(_catalogue),
    // No real files here: a lyrics file is whatever the test says it is.
    readLyrics: (path) async => _lyricsFiles[path],
  );
  audio.useLibrary(library);
  await library.reload();
  return audio;
}

Future<AudioServices> _open(
  WidgetTester tester, {
  Size size = const Size(412, 915),
  AudioServices? services,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final audio = services ?? await _services();
  await tester.pumpWidget(
    AudioScope(
      services: audio,
      child: MaterialApp(
        theme: portaTheme(Brightness.light),
        home: const AudioSearchScreen(),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return audio;
}

Future<void> _search(WidgetTester tester, String query) async {
  await tester.enterText(find.byType(TextField), query);
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pumpAndSettle();
}

double _top(WidgetTester tester, String text) =>
    tester.getTopLeft(find.text(text)).dy;

void main() {
  testWidgets('a line of the lyrics finds the song', (tester) async {
    _lyricsFiles['/music/Misc/j.lrc'] =
        '[00:01.00]Where the river don’t run\n[00:05.00]I will wait for you';
    addTearDown(_lyricsFiles.clear);
    final audio = await _services();
    await audio.store.setAddedLyrics(
      _catalogue[1].reference,
      'Nobody waits forever',
    );
    await _open(tester, services: audio);

    // Punctuation and capitals do not matter, and a phrase may cross lines.
    await _search(tester, 'DONT run I will');
    expect(find.text('Lyrics'), findsOneWidget);
    expect(find.text('Blue Note'), findsOneWidget);
    expect(
      find.textContaining('Where the river don’t run / I will wait for you'),
      findsOneWidget,
    );
    expect(find.textContaining('No audio matches'), findsNothing);

    // Lyrics added in PORTA are searched too.
    await _search(tester, 'waits forever');
    expect(find.text('Before Sunrise'), findsOneWidget);
    expect(find.text('Blue Note'), findsNothing);

    await _search(tester, 'zzzz');
    expect(find.textContaining('No audio matches'), findsOneWidget);
    expect(find.text('Lyrics'), findsNothing);
  });

  testWidgets('best matches come first and a hidden match says where it was', (
    tester,
  ) async {
    await _open(tester);
    await _search(tester, 'sunrise');
    expect(
      _top(tester, 'Sunrise Song'),
      lessThan(_top(tester, 'Before Sunrise')),
    );
    expect(_top(tester, 'Before Sunrise'), lessThan(_top(tester, 'Morning')));
    expect(_top(tester, 'Morning'), lessThan(_top(tester, 'Quiet')));
    // Quiet matched only through its folder.
    expect(find.textContaining('In folder Sunrise Collection'), findsOneWidget);
    // The others show their match already.
    expect(find.textContaining('In folder Misc'), findsNothing);
  });

  testWidgets('the searched words are marked in titles, artists and albums', (
    tester,
  ) async {
    await _open(tester);
    await _search(tester, 'sun mira');
    List<String> marked() => [
      for (final text in tester.widgetList<Text>(find.byType(Text)))
        if (text.textSpan case final TextSpan span)
          for (final child in span.children ?? const <InlineSpan>[])
            if (child is TextSpan && child.style?.fontWeight == FontWeight.w700)
              child.text!,
    ];
    // "Before Sunrise" by Mira: the title word and the artist both light up.
    expect(marked(), containsAll(['Sun', 'Mira']));
    // The rest of the title is not marked.
    expect(marked(), isNot(contains('Before Sunrise')));
    // Without a search nothing is marked.
    await _search(tester, '');
    expect(marked(), isEmpty);
  });

  testWidgets('scope chips carry counts and narrow the page', (tester) async {
    await _open(tester);
    await _search(tester, 'sunrise');
    expect(find.text('Tracks 4'), findsOneWidget);
    expect(find.text('Albums 1'), findsOneWidget);
    expect(find.text('Sunrise Sessions'), findsOneWidget, reason: 'album row');
    // Nothing is called a genre or an artist "sunrise", so no empty chips.
    expect(find.textContaining('Genres'), findsNothing);
    expect(find.textContaining('Artists'), findsNothing);

    await tester.tap(find.text('Albums 1'));
    await tester.pumpAndSettle();
    expect(find.text('Sunrise Sessions'), findsOneWidget);
    expect(find.text('Before Sunrise'), findsNothing, reason: 'tracks hidden');

    await tester.tap(find.text('Tracks 4'));
    await tester.pumpAndSettle();
    expect(find.text('Before Sunrise'), findsOneWidget);
    expect(
      find.text('Sunrise Sessions'),
      findsNothing,
      reason: 'albums hidden',
    );

    await tester.tap(find.text('All'));
    await tester.pumpAndSettle();
    expect(find.text('Sunrise Sessions'), findsOneWidget);
    expect(find.text('Before Sunrise'), findsOneWidget);
  });

  testWidgets('a genre can be found, and its row shows how many tracks', (
    tester,
  ) async {
    await _open(tester);
    await _search(tester, 'jazz');
    expect(find.text('Genres'), findsOneWidget);
    expect(find.text('Jazz'), findsOneWidget);
    expect(find.text('2 tracks'), findsWidgets);
  });

  testWidgets('the search sort is remembered for the next search', (
    tester,
  ) async {
    final audio = await _open(tester);
    await _search(tester, 'sunrise');
    await tester.tap(find.byTooltip(RegExp('^Sort:')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Title'), warnIfMissed: false);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    await _open(tester, services: audio);
    await _search(tester, 'sunrise');
    expect(find.byTooltip(RegExp('^Sort: Title')), findsOneWidget);
  });

  testWidgets('sorting changes the order and a second pick reverses it', (
    tester,
  ) async {
    await _open(tester);
    await _search(tester, 'sunrise');
    await tester.tap(find.byTooltip(RegExp('^Sort:')));
    await tester.pumpAndSettle();
    // The row, not its text, takes the touch.
    await tester.tap(find.text('Title'), warnIfMissed: false);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    // A to Z: Before, Morning, Quiet, Sunrise Song.
    expect(_top(tester, 'Before Sunrise'), lessThan(_top(tester, 'Morning')));
    expect(_top(tester, 'Morning'), lessThan(_top(tester, 'Quiet')));
    expect(_top(tester, 'Quiet'), lessThan(_top(tester, 'Sunrise Song')));

    await tester.tap(find.byTooltip(RegExp('^Sort:')));
    await tester.pumpAndSettle();
    expect(find.text('A to Z'), findsNWidgets(2));
    await tester.tap(find.widgetWithText(ListTile, 'Title'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(_top(tester, 'Sunrise Song'), lessThan(_top(tester, 'Quiet')));
    expect(_top(tester, 'Quiet'), lessThan(_top(tester, 'Morning')));

    await tester.tap(find.byTooltip(RegExp('^Sort:')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Best match'), warnIfMissed: false);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(
      _top(tester, 'Sunrise Song'),
      lessThan(_top(tester, 'Before Sunrise')),
    );
  });

  group('history', () {
    Future<void> submit(WidgetTester tester, String query) async {
      await tester.enterText(find.byType(TextField), query);
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
    }

    Future<void> clearBox(WidgetTester tester) async {
      await tester.tap(find.byTooltip('Clear search'));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
    }

    testWidgets(
      'submitted searches come back, newest first, and can be reused',
      (tester) async {
        await _open(tester);
        await submit(tester, 'jazz');
        await clearBox(tester);
        await submit(tester, 'folk');
        await clearBox(tester);

        expect(find.text('Recent searches'), findsOneWidget);
        expect(_top(tester, 'folk'), lessThan(_top(tester, 'jazz')));

        await tester.tap(find.text('jazz'));
        await tester.pumpAndSettle();
        expect(find.text('Blue Note'), findsOneWidget);
        expect(
          tester.widget<TextField>(find.byType(TextField)).controller!.text,
          'jazz',
        );
        // Using it again brings it to the top.
        await clearBox(tester);
        expect(_top(tester, 'jazz'), lessThan(_top(tester, 'folk')));
      },
    );

    testWidgets('one search can be removed without clearing the rest', (
      tester,
    ) async {
      final audio = await _open(tester);
      await submit(tester, 'jazz');
      await clearBox(tester);
      await submit(tester, 'folk');
      await clearBox(tester);

      await tester.tap(find.byTooltip('Remove "folk" from recent searches'));
      await tester.pumpAndSettle();
      expect(find.text('folk'), findsNothing);
      expect(find.text('jazz'), findsOneWidget);
      expect(audio.recentSearches, ['jazz']);

      await tester.tap(find.text('Clear all'));
      await tester.pumpAndSettle();
      expect(audio.recentSearches, isEmpty);
      expect(find.text('Search your local audio.'), findsOneWidget);
    });
  });

  for (final size in const [Size(1070, 494), Size(892, 412), Size(740, 360)]) {
    testWidgets(
      'fits in landscape at ${size.width.round()}x${size.height.round()}',
      (tester) async {
        final audio = await _open(tester, size: size);
        await _search(tester, 'sunrise');
        expect(tester.takeException(), isNull);
        await tester.tap(find.byTooltip(RegExp('^Sort:')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.tapAt(const Offset(2, 2));
        await tester.pumpAndSettle();
        audio.recentSearches.add('jazz');
        await tester.tap(find.byTooltip('Clear search'));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('Recent searches'), findsOneWidget);
      },
    );
  }
}
