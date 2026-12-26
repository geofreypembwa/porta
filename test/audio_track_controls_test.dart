import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/app/porta_theme.dart';
import 'package:porta/features/audio/audio_services.dart';
import 'package:porta/features/audio/data/audio_library.dart';
import 'package:porta/features/audio/data/audio_store.dart';
import 'package:porta/features/audio/domain/audio_track.dart';
import 'package:porta/features/audio/domain/tag_reader.dart';
import 'package:porta/features/audio/playback/audio_controller.dart';
import 'package:porta/features/audio/presentation/audio_workspace.dart';
import 'package:porta/features/audio/presentation/track_list_view.dart';
import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/library/local_library.dart';

import 'support/fake_audio.dart';
import 'support/test_file_access.dart';

final _now = DateTime(2026, 12, 20);

AudioTrack _song(
  String title, {
  required int minutes,
  required int daysOld,
  String ext = 'mp3',
}) => AudioTrack(
  reference: Uri.file('/music/$title.$ext'),
  details: FileDetails(name: '$title.$ext'),
  folder: '/music',
  duration: Duration(minutes: minutes),
  modified: _now.subtract(Duration(days: daysOld)),
  tags: AudioTags(title: title, artist: 'Band'),
);

final _catalogue = [
  _song('Alpha', minutes: 3, daysOld: 400),
  _song('Bravo', minutes: 12, daysOld: 5),
  _song('Charlie', minutes: 4, daysOld: 10, ext: 'flac'),
  _song('Delta', minutes: 2, daysOld: 100),
  _song('Echo', minutes: 15, daysOld: 2),
];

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
  );
  audio.useLibrary(library);
  await library.reload();
  return audio;
}

Future<AudioServices> _open(
  WidgetTester tester, {
  Size size = const Size(412, 915),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final audio = await _services();
  await tester.pumpWidget(
    AudioScope(
      services: audio,
      child: MaterialApp(
        theme: portaTheme(Brightness.light),
        home: const AudioWorkspaceScreen(),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
  return audio;
}

double _top(WidgetTester tester, String text) =>
    tester.getTopLeft(find.text(text)).dy;

Finder _sortButton() => find.byWidgetPredicate(
  (w) => w is IconButton && (w.tooltip?.startsWith('Sort:') ?? false),
);

Finder _filterButton() => find.byWidgetPredicate(
  (w) =>
      w is IconButton && w.tooltip != null && (w.tooltip!.startsWith('Filter')),
);

void main() {
  group('sort words and defaults', () {
    test('dates and plays start with the big end, words with A to Z', () {
      expect(TrackSort.added.words.bigEndFirst, isTrue);
      expect(TrackSort.modified.words.bigEndFirst, isTrue);
      expect(TrackSort.plays.words.bigEndFirst, isTrue);
      expect(TrackSort.title.words.bigEndFirst, isFalse);
      expect(TrackSort.duration.words.bigEndFirst, isTrue);
    });

    test('each order says what up and down mean', () {
      expect(TrackSort.title.words.ascending, 'A to Z');
      expect(TrackSort.title.words.descending, 'Z to A');
      expect(TrackSort.added.words.ascending, 'Oldest first');
      expect(TrackSort.added.words.descending, 'Newest first');
      expect(TrackSort.duration.words.ascending, 'Shortest first');
      expect(TrackSort.duration.words.descending, 'Longest first');
      expect(TrackSort.plays.words.ascending, 'Fewest first');
      expect(TrackSort.plays.words.descending, 'Most first');
    });
  });

  group('the track filter', () {
    test('counts how many filters are on and can be copied', () {
      const filter = TrackFilter();
      expect(filter.active, isFalse);
      expect(filter.count, 0);
      final on = filter.copyWith(
        favoritesOnly: true,
        formats: {'MP3', 'FLAC'},
        unplayedOnly: true,
      );
      expect(on.count, 3, reason: 'two formats are one filter');
      expect(on.copyWith(favoritesOnly: false).count, 2);
      expect(on.copyWith(formats: {}).formats, isEmpty);
    });

    test('unplayed and recent look at plays and the file date', () async {
      final audio = await _services();
      final alpha = _catalogue[0];
      final echo = _catalogue[4];
      audio.store.countPlay(alpha.reference);

      const unplayed = TrackFilter(unplayedOnly: true);
      expect(unplayed.accepts(alpha, audio), isFalse);
      expect(unplayed.accepts(echo, audio), isTrue);

      const recent = TrackFilter(recentOnly: true);
      expect(recent.accepts(alpha, audio, now: _now), isFalse);
      expect(recent.accepts(echo, audio, now: _now), isTrue);
      expect(
        recent.accepts(_catalogue[2], audio, now: _now),
        isTrue,
        reason: '10 days old',
      );
      expect(
        recent.accepts(_catalogue[3], audio, now: _now),
        isFalse,
        reason: '100 days old',
      );
      // A track with no file date cannot be called new.
      expect(
        recent.accepts(
          AudioTrack(
            reference: Uri.file('/music/x.mp3'),
            details: const FileDetails(name: 'x.mp3'),
          ),
          audio,
          now: _now,
        ),
        isFalse,
      );
    });
  });

  group('the sort sheet', () {
    testWidgets(
      'stays open, applies at once and turns around on a second tap',
      (tester) async {
        await _open(tester);
        await tester.tap(_sortButton());
        await tester.pumpAndSettle();
        expect(find.text('Sort by'), findsOneWidget);

        await tester.tap(find.text('Duration'));
        await tester.pumpAndSettle();
        expect(find.text('Sort by'), findsOneWidget, reason: 'the sheet stays');
        // The chosen order names its direction; the segments show both.
        expect(find.text('Longest first'), findsNWidgets(2));
        expect(find.text('Shortest first'), findsOneWidget);
        Set<bool> segment() => tester
            .widget<SegmentedButton<bool>>(find.byType(SegmentedButton<bool>))
            .selected;
        expect(segment(), {true});
        // The list behind the sheet already follows: Echo is 15 minutes.
        expect(_top(tester, 'Echo'), lessThan(_top(tester, 'Delta')));

        await tester.tap(find.text('Duration'));
        await tester.pumpAndSettle();
        expect(segment(), {false});

        await tester.tap(find.text('Done'));
        await tester.pumpAndSettle();
        expect(find.text('Sort by'), findsNothing);
        expect(_top(tester, 'Delta'), lessThan(_top(tester, 'Echo')));
        expect(
          tester.widget<IconButton>(_sortButton()).tooltip,
          'Sort: Duration, Shortest first',
        );
      },
    );

    testWidgets('a date order starts newest first and the segments flip it', (
      tester,
    ) async {
      await _open(tester);
      await tester.tap(_sortButton());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Date modified'));
      await tester.pumpAndSettle();
      expect(find.text('Newest first'), findsWidgets);
      expect(
        tester
            .widget<SegmentedButton<bool>>(find.byType(SegmentedButton<bool>))
            .selected,
        {true},
      );
      await tester.tap(find.text('Oldest first'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      // Oldest first: Alpha (400 days) before Echo (2 days).
      expect(_top(tester, 'Alpha'), lessThan(_top(tester, 'Echo')));
    });
  });

  group('the filter sheet', () {
    testWidgets('filters stay after leaving the list', (tester) async {
      final audio = await _open(tester);
      await tester.tap(_filterButton());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Long recordings only'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Show 2 tracks'));
      await tester.pumpAndSettle();
      // The list is built afresh, as after another tab or a restart.
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        AudioScope(
          services: audio,
          child: const MaterialApp(home: AudioWorkspaceScreen()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('2 of 5 tracks'), findsOneWidget);
      expect(
        TrackFilter.decode(audio.store.filterFor('tracks')).longFormOnly,
        isTrue,
      );
    });

    testWidgets(
      'the button shows the count as it changes, and Show all resets',
      (tester) async {
        await _open(tester);
        expect(find.text('5 tracks'), findsOneWidget);
        await tester.tap(_filterButton());
        await tester.pumpAndSettle();
        expect(find.text('Show all'), findsOneWidget);

        await tester.tap(find.text('Long recordings only'));
        await tester.pumpAndSettle();
        // Bravo (12) and Echo (15) are 10 minutes or more.
        expect(find.text('Show 2 tracks'), findsOneWidget);
        await tester.tap(find.text('New in the last 30 days'));
        await tester.pumpAndSettle();
        expect(find.text('Show 2 tracks'), findsOneWidget);
        await tester.tap(find.text('Not played yet'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Show 2 tracks'));
        await tester.pumpAndSettle();
        expect(find.text('2 of 5 tracks'), findsOneWidget);
        expect(find.text('Alpha'), findsNothing);
        expect(find.text('Bravo'), findsOneWidget);
        expect(
          tester.widget<IconButton>(_filterButton()).tooltip,
          'Filter: 3 on',
        );
        final semantics = tester.ensureSemantics();
        expect(find.bySemanticsLabel('3'), findsNothing);
        semantics.dispose();

        await tester.tap(_filterButton());
        await tester.pumpAndSettle();
        await tester.tap(find.text('Clear'));
        await tester.pumpAndSettle();
        expect(find.text('Show all'), findsOneWidget);
        await tester.tap(find.text('Show all'));
        await tester.pumpAndSettle();
        expect(find.text('5 tracks'), findsOneWidget);
        expect(find.text('Alpha'), findsOneWidget);
      },
    );

    testWidgets(
      'a format filter and a played track fall out of Not played yet',
      (tester) async {
        final audio = await _open(tester);
        audio.store.countPlay(_catalogue[1].reference);
        await tester.pump();
        await tester.tap(_filterButton());
        await tester.pumpAndSettle();
        await tester.tap(find.text('Not played yet'));
        await tester.pumpAndSettle();
        expect(find.text('Show 4 tracks'), findsOneWidget);
        await tester.tap(find.text('FLAC'));
        await tester.pumpAndSettle();
        expect(find.text('Show 1 track'), findsOneWidget);
      },
    );
  });

  for (final size in const [Size(1070, 494), Size(892, 412), Size(740, 360)]) {
    testWidgets(
      'both sheets fit in landscape at ${size.width.round()}x${size.height.round()}',
      (tester) async {
        await _open(tester, size: size);
        await tester.tap(_sortButton());
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.tap(find.text('Done'));
        await tester.pumpAndSettle();
        await tester.tap(_filterButton());
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('Show all'), findsOneWidget);
      },
    );
  }
}
