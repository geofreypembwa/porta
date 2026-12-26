import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/app/porta_theme.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/library/local_library.dart';
import 'package:porta/features/video/data/video_store.dart';
import 'package:porta/features/video/domain/shows.dart';
import 'package:porta/features/video/domain/video_item.dart';
import 'package:porta/features/video/presentation/movie_spotlight.dart';
import 'package:porta/features/video/presentation/movies_view.dart';
import 'package:porta/features/video/presentation/series_view.dart';
import 'package:porta/features/video/video_services.dart';

VideoItem video(
  String name, {
  String folder = '/videos',
  Duration? length = const Duration(minutes: 20),
}) => VideoItem(
  reference: Uri.file('$folder/$name'),
  details: FileDetails(name: name, byteLength: 10),
  folder: folder,
  info: VideoInfo(duration: length),
);

(String, int, int?)? read(VideoItem item) => switch (episodeOf(item)) {
  final episode? => (episode.show, episode.season, episode.number),
  null => null,
};

bool? _none(Uri _) => null;

void main() {
  group('episodes', () {
    test('are read from the name', () {
      expect(read(video('The.Wire.S01E02.720p.mkv')), ('The Wire', 1, 2));
      expect(read(video('dark - s2 e10 - title.mp4')), ('dark', 2, 10));
      expect(read(video('Lost 3x07.avi')), ('Lost', 3, 7));
      expect(read(video('S01E01.mp4', folder: '/tv/Fargo')), ('Fargo', 1, 1));
      expect(read(video('S02E03.mp4', folder: '/tv/Fargo/Season 2')), (
        'Fargo',
        2,
        3,
      ));
    });

    test('are read from a season folder', () {
      expect(read(video('03 - Pilot.mp4', folder: '/tv/Silo/Season 1')), (
        'Silo',
        1,
        3,
      ));
      expect(read(video('Finale.mp4', folder: '/tv/Silo/season_2')), (
        'Silo',
        2,
        null,
      ));
    });

    test('are not guessed from sizes, dates or camera folders', () {
      for (final name in [
        'wallpaper 1920x1080.mp4',
        'VID-20261224-WA0001.mp4',
        'holiday.mp4',
        'phones10e5.mp4',
        'relay 4x100m.mp4',
      ]) {
        expect(read(video(name)), isNull, reason: name);
      }
      expect(read(video('Trip S01E01.mp4', folder: '/s/DCIM/Camera')), isNull);
      expect(read(video('01.mp4', folder: '/Season 1')), isNull);
    });

    test('are grouped by show and put in watching order', () {
      final shows = showsAmong(
        [
          video('Silo S02E01.mp4'),
          video('silo S01E02.mp4'),
          video('Silo S01E01.mp4'),
          video('Dark S01E01.mp4'),
          video('Dark S01E02.mp4'),
          video('film.mp4'),
        ],
        isMovie: (uri) => uri.path.endsWith('Dark%20S01E02.mp4') ? true : null,
        inSeries: (uri) =>
            uri.path.endsWith('Dark%20S01E01.mp4') ? false : null,
      );
      expect([for (final show in shows) show.key], ['silo']);
      expect(
        [for (final item in shows.single.videos) item.filename],
        ['Silo S01E01.mp4', 'silo S01E02.mp4', 'Silo S02E01.mp4'],
      );
      expect(shows.single.seasons, [1, 2]);
      expect(
        shows.single.nextUp((item) => item.filename.contains('E01'))?.filename,
        'silo S01E02.mp4',
      );
    });
  });

  group('one show', () {
    test('is read from more spellings of name and folder', () {
      expect(read(video('[Grp] Dark.S01E02.mkv')), ('Dark', 1, 2));
      expect(read(video('www.site.com - Dark S01E02.mkv')), ('Dark', 1, 2));
      expect(read(video('Dark (2017) S01E02.mkv')), ('Dark', 1, 2));
      expect(read(video('Dark Season 2 Episode 3.mkv')), ('Dark', 2, 3));
      expect(read(video('Dark Episode 5.mkv')), ('Dark', 1, 5));
      expect(read(video('Dark.S01E01E02.mkv')), ('Dark', 1, 1));
      expect(read(video('Dark_1080P_S01_E02.mkv')), ('Dark', 1, 2));
      expect(read(video('Dark 720p S01E02.mkv')), ('Dark', 1, 2));
      expect(read(video('04.mkv', folder: '/tv/Dark S02')), ('Dark', 2, 4));
      expect(read(video('E05.mkv', folder: '/tv/Dark/Season 3 (1080p)')), (
        'Dark',
        3,
        5,
      ));
      expect(read(video('Ep 6.mkv', folder: '/tv/Dark.Season.3.720p')), (
        'Dark',
        3,
        6,
      ));
    });

    test('stays one however its files spell it', () {
      final shows = showsAmong(
        [
          video('The.Office.US.S01E01.mkv'),
          video('the office (us) S02E01.mkv'),
          video('The Office - US 3x01.mkv'),
          video('03.mkv', folder: '/tv/The Office US (2005)/Season 4'),
          video('The Office US S05E01.mkv'),
          video('The Office US S05E02.mkv'),
        ],
        isMovie: _none,
        inSeries: _none,
      );
      expect(shows, hasLength(1));
      expect(shows.single.seasons, [1, 2, 3, 4, 5]);
      expect(shows.single.name, 'The Office US');
    });

    test('a title tag inside the file does not rename it', () {
      final tagged = VideoItem(
        reference: Uri.file('/v/Dark S01E01.mkv'),
        details: const FileDetails(name: 'Dark S01E01.mkv', byteLength: 1),
        info: const VideoInfo(title: '暗黑 第一集'),
      );
      expect(tagged.title, 'Dark S01E01');
      expect(tagged.copyWith(customTitle: 'Mine').title, 'Mine');
    });
  });

  group('what is a movie', () {
    bool movie(VideoItem item, {bool? chosen, bool? series}) =>
        isMovie(item, chosen: (_) => chosen, inSeries: (_) => series);
    const long = Duration(minutes: 40);

    test('40 minutes or more, not filmed and not an episode', () {
      expect(movie(video('a.mp4', length: long)), isTrue);
      expect(
        movie(video('a.mp4', length: long - const Duration(seconds: 1))),
        isFalse,
      );
      expect(movie(video('a.mp4', length: null)), isFalse);
      expect(
        movie(video('a.mp4', folder: '/s/DCIM/Camera', length: long)),
        isFalse,
      );
      expect(movie(video('Show S01E01.mp4', length: long)), isFalse);
      expect(
        movie(video('Show S01E01.mp4', length: long), series: false),
        isTrue,
      );
    });

    test('what the person decided wins, and is remembered', () {
      expect(movie(video('a.mp4'), chosen: true), isTrue);
      expect(movie(video('a.mp4', length: long), chosen: false), isFalse);
      final record = VideoRecord(
        seen: DateTime(2026),
        movie: false,
        series: false,
      );
      final again = VideoRecord.decode(record.toJson())!;
      expect((again.movie, again.series), (false, false));
      final empty = VideoRecord.decode(
        VideoRecord(seen: DateTime(2026)).toJson(),
      )!;
      expect((empty.movie, empty.series), (null, null));
      expect(showsAmong([], isMovie: _none, inSeries: _none), isEmpty);
    });
  });

  group('tabs', () {
    late Directory root;
    late VideoServices services;

    setUp(() => root = Directory.systemTemp.createTempSync('porta-shows'));
    tearDown(() => root.deleteSync(recursive: true));

    Future<void> open(
      WidgetTester tester,
      Widget view, {
      List<(String, int)> files = const [
        ('Long film.mp4', 90),
        ('short.mp4', 5),
        ('tv/Silo/Season 1/01.mp4', 50),
        ('tv/Silo/Season 2/01.mp4', 50),
      ],
    }) async {
      tester.view
        ..physicalSize = const Size(412, 915)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      services = VideoServices.inMemory();
      addTearDown(services.dispose);
      final known = LocalLibrary();
      final library = services.library(library: known);
      await tester.runAsync(() async {
        for (final (path, minutes) in files) {
          final file = File('${root.path}/$path')..createSync(recursive: true);
          final entry = LibraryFile(
            file.uri,
            FileDetails(name: file.uri.pathSegments.last, byteLength: 10),
          );
          await known.record(entry);
          services.store.saveInfo(
            file.uri,
            signature: '10:null',
            info: VideoInfo(duration: Duration(minutes: minutes)),
          );
        }
        await library.reload();
      });
      await tester.pumpWidget(
        VideoScope(
          services: services,
          child: MaterialApp(
            theme: portaTheme(Brightness.light),
            home: Scaffold(body: view),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('Movies headlines an unstarted film once there are three', (
      tester,
    ) async {
      await open(
        tester,
        const MoviesView(),
        files: const [('a.mp4', 90), ('b.mp4', 100), ('c.mp4', 110)],
      );
      final banner = find.byType(MovieSpotlight);
      expect(banner, findsOneWidget);
      final first = tester.widget<MovieSpotlight>(banner).movie;
      // Once it is started it lives under Continue, so another takes over.
      await tester.runAsync(
        () => services.store.savePosition(
          first.reference,
          const Duration(minutes: 10),
          first.duration!,
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.widget<MovieSpotlight>(banner).movie, isNot(first));
    });

    testWidgets('Movies lists films, and the menu takes one out', (
      tester,
    ) async {
      await open(tester, const MoviesView());
      expect(find.text('1 movie'), findsOneWidget);
      expect(find.text('Long film'), findsOneWidget);
      await tester.longPress(find.text('Long film'));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.tap(find.byTooltip('More actions'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Not a movie'),
        200,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.tap(find.text('Not a movie'));
      await tester.pumpAndSettle();
      expect(find.text('Long film'), findsNothing);
      expect(find.textContaining('40 minutes or more'), findsOneWidget);
    });

    testWidgets('Movies continues films only', (tester) async {
      await open(tester, const MoviesView());
      await tester.runAsync(() async {
        for (final name in ['Long film.mp4', 'short.mp4']) {
          await services.store.savePosition(
            File('${root.path}/$name').uri,
            const Duration(minutes: 1),
            const Duration(minutes: 4),
          );
        }
      });
      await tester.pumpAndSettle();
      expect(find.text('Continue watching'), findsOneWidget);
      // The card and the poster; the short video is in neither.
      expect(find.text('Long film'), findsNWidgets(2));
      expect(find.text('short'), findsNothing);
      // Its own menu, and no See all, which would list every video.
      expect(find.byTooltip('Remove Long film from Continue'), findsOneWidget);
      expect(find.text('See all'), findsNothing);

      await tester.runAsync(
        () => services.store.updateSettings({'continueRow': false}),
      );
      await tester.pumpAndSettle();
      expect(find.text('Continue watching'), findsNothing);
      expect(find.text('Long film'), findsOneWidget);
      expect(
        VideoSettings.decode(services.store.settings.toJson()).continueRow,
        isFalse,
      );
    });

    testWidgets('a show lists episodes in watching order', (tester) async {
      await open(
        tester,
        const ShowScreen(showKey: 'dune'),
        files: [('Dune 1x02.mp4', 20), ('Dune S01E01.mp4', 20)],
      );
      expect(
        tester.getTopLeft(find.text('Dune S01E01')).dy,
        lessThan(tester.getTopLeft(find.text('Dune 1x02')).dy),
      );
    });

    testWidgets('Series opens a show by season', (tester) async {
      await open(tester, const SeriesView());
      expect(find.text('Silo'), findsOneWidget);
      expect(find.text('2 episodes · 2 to watch'), findsOneWidget);
      await tester.tap(find.text('Silo'));
      await tester.pumpAndSettle();
      expect(find.text('Next: 01'), findsOneWidget);
      expect(find.text('1 video'), findsOneWidget);
      await tester.tap(find.text('Season 2'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Season 2'))
            .selected,
        isTrue,
      );
    });
  });
}
