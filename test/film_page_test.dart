import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/app/porta_theme.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/library/local_library.dart';
import 'package:porta/features/video/data/film_files.dart';
import 'package:porta/features/video/data/video_store.dart';
import 'package:porta/features/video/domain/details.dart';
import 'package:porta/features/video/domain/video_item.dart';
import 'package:porta/features/video/presentation/film_page.dart';
import 'package:porta/features/video/presentation/movies_view.dart';
import 'package:porta/features/video/video_services.dart';

void main() {
  late Directory root;
  setUp(() => root = Directory.systemTemp.createTempSync('porta-film'));
  tearDown(() => root.deleteSync(recursive: true));

  File write(String name, [String text = 'x']) => File('${root.path}/$name')
    ..createSync(recursive: true)
    ..writeAsStringSync(text);

  VideoItem film(File file) => VideoItem(
    reference: file.uri,
    details: FileDetails(name: file.uri.pathSegments.last, byteLength: 10),
  );

  group('files beside a film', () {
    test('give a poster, a description and subtitles', () async {
      final video = write('Heat.mp4');
      write('Heat.jpg');
      write('Heat.en.srt');
      write(
        'Heat.nfo',
        '<movie><title>Heat &amp; Dust</title><year>1995</year>'
            '<plot>A long day.</plot><genre>Crime</genre>'
            '<genre>Drama</genre></movie>',
      );
      final files = await readFilmFiles(film(video));
      expect(files.poster, '${root.path}/Heat.jpg');
      expect(
        (files.title, files.year, files.plot),
        ('Heat & Dust', 1995, 'A long day.'),
      );
      expect(files.genres, ['Crime', 'Drama']);
      expect(files.subtitles.single.language, 'en');
    });

    test('a folder poster belongs to a film only when it is alone', () async {
      final video = write('One.mp4');
      write('poster.jpg');
      write('movie.nfo', '<title>Alone</title>');
      var files = await readFilmFiles(film(video));
      expect(files.poster, '${root.path}/poster.jpg');
      expect(files.title, 'Alone');
      write('Two.mp4');
      files = await readFilmFiles(film(video));
      expect((files.poster, files.title), (null, null));
    });

    test('large files and links are not read', () async {
      final video = write('Big.mp4');
      write('Big.nfo', '<title>${'a' * (65 << 10)}</title>');
      final elsewhere = write('other/secret.jpg');
      Link('${root.path}/Big.jpg').createSync(elsewhere.path);
      final files = await readFilmFiles(film(video));
      expect((files.poster, files.title), (null, null));
    });

    test('entities are never expanded', () async {
      final video = write('Bomb.mp4');
      write('Bomb.nfo', '<!DOCTYPE x [<!ENTITY a "boom">]><title>&a;</title>');
      expect((await readFilmFiles(film(video))).title, '&a;');
    });
  });

  group('details', () {
    test('are bounded and survive saving', () {
      final details = VideoDetails.decode({
        'year': 1700,
        'stars': 9,
        'note': 'n' * 3000,
        'tags': ['War', ' war ', '', for (var i = 0; i < 20; i++) 't$i'],
      })!;
      expect(details.year, isNull);
      expect(details.stars, 5);
      expect(details.note, hasLength(VideoDetails.maxNote));
      expect(details.tags, hasLength(VideoDetails.maxTags));
      expect(details.tags.where((t) => t.toLowerCase() == 'war'), ['War']);
      expect(VideoDetails.decode(details.toJson())!.tags, details.tags);
      expect(VideoDetails.decode(<String, dynamic>{}), isNull);
    });

    test('follow a renamed file and go with a deleted one', () async {
      final store = VideoStore();
      final from = Uri.file('/a.mp4');
      final to = Uri.file('/b.mp4');
      await store.setDetails(from, const VideoDetails(stars: 4));
      await store.replaceReference(from, to);
      expect((store.details(from).stars, store.details(to).stars), (0, 4));
      await store.forgetReference(to);
      expect(store.details(to).isEmpty, isTrue);
    });
  });

  group('screens', () {
    late VideoServices services;
    late File video;

    Future<void> open(WidgetTester tester, {Size? size}) async {
      tester.view
        ..physicalSize = size ?? const Size(412, 915)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      services = VideoServices.inMemory();
      addTearDown(services.dispose);
      final known = LocalLibrary();
      final library = services.library(library: known);
      await tester.runAsync(() async {
        for (final name in ['Heat.mp4', 'Up.mp4']) {
          video = write(name);
          await known.record(LibraryFile(video.uri, film(video).details));
          services.store.saveInfo(
            video.uri,
            signature: '10:null',
            info: const VideoInfo(duration: Duration(minutes: 90)),
          );
        }
        await library.reload();
      });
      await tester.pumpWidget(
        VideoScope(
          services: services,
          child: MaterialApp(
            theme: portaTheme(Brightness.light),
            home: const Scaffold(body: MoviesView()),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> rate(WidgetTester tester) async {
      await tester.tap(find.text('Heat'));
      await tester.pumpAndSettle();
      expect(find.byType(FilmPage), findsOneWidget);
      await tester.tap(find.byTooltip('Edit details'));
      await tester.pumpAndSettle();
      final fields = find.byType(TextField);
      await tester.enterText(fields.at(0), 'The Heat');
      await tester.enterText(fields.at(1), '1995');
      await tester.tap(find.byTooltip('4 of 5 stars'));
      await tester.enterText(fields.at(2), 'Crime');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
    }

    testWidgets('a film page shows what the person wrote', (tester) async {
      await open(tester);
      await rate(tester);
      expect(find.text('The Heat'), findsOneWidget);
      expect(find.textContaining('1995 · '), findsOneWidget);
      expect(find.widgetWithText(Chip, 'Crime'), findsOneWidget);
      expect(find.text('Play'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('2 movies'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilterChip, 'Crime'));
      await tester.pumpAndSettle();
      expect(find.text('1 movie'), findsOneWidget);
      expect(find.text('Up'), findsNothing);
    });

    testWidgets('a film page fits a phone on its side', (tester) async {
      await open(tester, size: const Size(740, 360));
      await tester.tap(find.text('Heat'));
      await tester.pumpAndSettle();
      expect(find.text('Play').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
