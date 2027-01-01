import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/features/audio/data/json_file.dart';
import 'package:porta/features/bin/bin.dart';
import 'package:porta/features/device_library/device_library.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/shared/file_labels.dart';
import 'package:porta/features/images/domain/image_groups.dart';
import 'package:porta/features/gallery/presentation/gallery_folders.dart';
import 'package:porta/features/gallery/data/gallery_store.dart';
import 'package:porta/features/gallery/domain/gallery_item.dart';
import 'package:porta/features/gallery/domain/memories.dart';
import 'package:porta/features/gallery/presentation/featured_memory.dart';
import 'package:porta/features/gallery/presentation/gallery_cover.dart';
import 'package:porta/features/gallery/presentation/memory_screen.dart';
import 'package:porta/features/images/tools/clean_up_screen.dart';
import 'package:porta/features/gallery/gallery_services.dart';
import 'package:porta/features/gallery/presentation/clip_page.dart';
import 'package:porta/features/gallery/presentation/gallery_collections.dart';
import 'package:porta/features/gallery/presentation/gallery_screen.dart';
import 'package:porta/features/gallery/presentation/gallery_timeline.dart';
import 'package:porta/shared/picture_timeline.dart';
import 'package:porta/features/images/domain/image_item.dart';
import 'package:porta/features/images/image_services.dart';
import 'package:porta/features/images/image_viewer_screen.dart';
import 'package:porta/features/library/local_library.dart';
import 'package:porta/features/media/playback_session.dart';
import 'package:porta/features/video/data/video_platform.dart';
import 'package:porta/features/video/domain/video_item.dart';
import 'package:porta/features/video/presentation/clip_cover.dart';
import 'package:porta/features/video/video_services.dart';

import 'support/fake_video.dart';

const _fixture = 'test/fixtures/images/sample.png';

GalleryItem _photo(String name, {DateTime? date, String folder = '/s/DCIM'}) =>
    GalleryItem.photo(
      ImageItem(
        reference: Uri.file('$folder/$name'),
        details: FileDetails(name: name, byteLength: 10),
        folder: folder,
        modified: date,
      ),
    );

GalleryItem _clip(String name, {DateTime? date}) => GalleryItem.clip(
  VideoItem(
    reference: Uri.file('/s/DCIM/$name'),
    details: FileDetails(name: name, byteLength: 10),
    folder: '/s/DCIM',
    modified: date,
  ),
);

/// Lets real file reads finish between frames.
Future<void> _settle(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 100 && !done(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
  expect(done(), isTrue, reason: 'timed out');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final now = DateTime(2026, 12, 24, 15);
  late Directory root;
  setUp(() => root = Directory.systemTemp.createTempSync('porta-gallery-'));
  tearDown(() => root.deleteSync(recursive: true));

  group('what belongs where', () {
    test('the camera is DCIM on any volume, without screenshots', () {
      for (final folder in [
        '/storage/emulated/0/DCIM/Camera',
        '/storage/EF9E-F268/DCIM/100IMAGE',
        '/storage/emulated/0/dcim',
      ]) {
        expect(isCameraFolder(folder), isTrue, reason: folder);
      }
      for (final folder in [
        '/storage/emulated/0/DCIM/Screenshots',
        '/storage/emulated/0/DCIM/Screen recordings',
        '/storage/emulated/0/DCIM/ScreenRecorder',
        '/storage/emulated/0/Download',
        '/storage/emulated/0/Pictures/MyDCIMcopy',
      ]) {
        expect(isCameraFolder(folder), isFalse, reason: folder);
      }
    });

    test(
      'an added folder brings what is below it, not its neighbours',
      () async {
        final gallery = GalleryServices();
        expect(gallery.shows('/s/DCIM/Camera'), isTrue);
        expect(gallery.shows('/s/Trips'), isFalse);
        expect(gallery.shows(null), isFalse);
        await gallery.store.addFolder('/s/Trips');
        expect(gallery.shows('/s/Trips'), isTrue);
        expect(gallery.shows('/s/Trips/2026'), isTrue);
        expect(gallery.shows('/s/Trips old'), isFalse);
        await gallery.store.setCamera(false);
        expect(gallery.shows('/s/DCIM/Camera'), isFalse);
        await gallery.store.removeFolder('/s/Trips');
        expect(gallery.shows('/s/Trips'), isFalse);
      },
    );

    test('choices are kept, and damaged ones fall back', () async {
      final file = File('${root.path}/gallery.json');
      GalleryStore store() =>
          GalleryStore(data: JsonFile(() async => file, maxBytes: 1 << 20));
      final first = store();
      await first.setCamera(false);
      await first.setDensity(9);
      await first.addFolder('/s/Trips');
      final second = store();
      await second.load();
      expect(second.camera, isFalse);
      expect(second.density, GalleryStore.densities - 1);
      expect(second.folders, ['/s/Trips']);

      file.writeAsStringSync('{"density": 50, "folders": [1, "", "/a", "/a"]}');
      final third = store();
      await third.load();
      expect(third.camera, isTrue);
      expect(third.density, 1);
      expect(third.folders, ['/a']);

      file.writeAsStringSync('not json');
      final fourth = store();
      await fourth.load();
      expect(fourth.storageFailed, isTrue);
      expect(file.readAsStringSync(), 'not json');
    });
  });

  group('dates', () {
    test('photos and clips share one order, newest first', () {
      final items = newestFirst([
        _photo('none.jpg'),
        _photo('b.jpg', date: DateTime(2026, 12, 23, 9)),
        _clip('VID_20261224_080000.mp4', date: DateTime(2020)),
        _photo('a.jpg', date: DateTime(2026, 12, 23, 10)),
      ]);
      expect(
        [for (final item in items) item.file.details.name],
        ['VID_20261224_080000.mp4', 'a.jpg', 'b.jpg', 'none.jpg'],
      );
      expect(
        [
          for (final section in gallerySections(items, now: now))
            (section.title, section.items.length),
        ],
        [('Today', 1), ('Yesterday', 2), ('No date', 1)],
      );
      expect(
        [
          for (final s in gallerySections(items, now: now, byMonth: true))
            s.title,
        ],
        ['December 2026', 'No date'],
      );
    });

    test('day names', () {
      expect(dayTitle(DateTime(2026, 12, 20), now), 'Sunday, 20 December');
      expect(dayTitle(DateTime(2025, 12, 24), now), '24 December 2025');
      expect(dayTitle(DateTime(2026, 2, 28), DateTime(2026, 3)), 'Yesterday');
    });

    test('on this day looks at earlier years only', () {
      final memories = onThisDay(
        newestFirst([
          _photo('today.jpg', date: DateTime(2026, 12, 24)),
          _photo('a.jpg', date: DateTime(2025, 12, 24, 8)),
          _photo('b.jpg', date: DateTime(2025, 12, 24, 9)),
          _photo('c.jpg', date: DateTime(2023, 12, 24)),
          _photo('other.jpg', date: DateTime(2025, 12, 23)),
          _photo('month.jpg', date: DateTime(2025, 11, 24)),
        ]),
        now,
      );
      expect(
        [for (final memory in memories) (memory.years, memory.items.length)],
        [(1, 2), (3, 1)],
      );
    });

    test('months and years keep the order and leave out what has no date', () {
      final items = newestFirst([
        _photo('a.jpg', date: DateTime(2026, 12, 2)),
        _photo('b.jpg', date: DateTime(2026, 12, 20)),
        _photo('c.jpg', date: DateTime(2026, 6, 1)),
        _photo('d.jpg', date: DateTime(2025, 6, 1)),
        _photo('none.jpg'),
      ]);
      expect(
        [
          for (final period in galleryPeriods(items))
            (period.date, period.items.length),
        ],
        [
          (DateTime(2026, 12), 2),
          (DateTime(2026, 6), 1),
          (DateTime(2025, 6), 1),
        ],
      );
      expect(
        [
          for (final period in galleryPeriods(items, byYear: true))
            (period.date, period.items.length),
        ],
        [(DateTime(2026), 3), (DateTime(2025), 1)],
      );
      String? at(DateTime day) =>
          firstOnOrBefore(items, day)?.file.details.name;
      expect(at(DateTime(2027)), 'b.jpg');
      expect(at(DateTime(2026, 12, 2)), 'a.jpg');
      expect(at(DateTime(2026, 12)), 'c.jpg');
      expect(at(DateTime(2000)), 'd.jpg', reason: 'the oldest there is');
      expect(firstOnOrBefore([_photo('none.jpg')], now), isNull);
    });

    test('album covers and pins are kept, and follow a new name', () async {
      final file = File('${root.path}/albums.json');
      GalleryStore store() =>
          GalleryStore(data: JsonFile(() async => file, maxBytes: 1 << 20));
      final first = store();
      await first.setCover('Lake', Uri.file('/s/a.jpg'));
      await first.setPinned('Lake', true);
      await first.renameAlbum('Lake', 'Summer');
      final second = store();
      await second.load();
      expect(second.cover('Summer'), Uri.file('/s/a.jpg'));
      expect(second.cover('Lake'), isNull);
      expect(second.pinned, ['Summer']);
      await second.forgetAlbum('Summer');
      final third = store();
      await third.load();
      expect(third.cover('Summer'), isNull);
      expect(third.pinned, isEmpty);
    });

    test('an album shows its chosen cover while it holds it', () {
      final items = [
        _photo('new.jpg', date: DateTime(2026, 2)),
        _photo('old.jpg', date: DateTime(2026)),
      ];
      GalleryItem? of(Uri? cover) =>
          albumCover((name: 'A', items: items, cover: cover));
      expect(of(null), items.first);
      expect(of(items.last.reference), items.last);
      expect(of(Uri.file('/gone.jpg')), items.first);
    });

    test('memories come from dates, play oldest first and can be hidden', () {
      final items = newestFirst([
        _photo('a.jpg', date: DateTime(2025, 12, 24, 8)),
        _photo('b.jpg', date: DateTime(2025, 12, 24, 9)),
        for (var i = 0; i < 4; i++)
          _photo('m$i.jpg', date: DateTime(2025, 12, 2)),
        for (var i = 0; i < 30; i++)
          _photo('busy$i.jpg', date: DateTime(2026, 6, 14, 1, i)),
        for (var i = 0; i < 9; i++)
          _photo('recent$i.jpg', date: DateTime(2026, 12, 20)),
      ]);
      final found = memoriesAt(items, now);
      expect(
        [for (final memory in found) (memory.title, memory.items.length)],
        [('On this day', 2), ('December last year', 6), ('A busy day', 20)],
      );
      expect(
        [for (final item in found.first.items) item.file.details.name],
        ['a.jpg', 'b.jpg'],
      );
      // Twenty of thirty, from the first to the last.
      final busy = found.last.items;
      expect(busy.first.file.details.name, 'busy0.jpg');
      expect(busy.last.file.details.name, 'busy29.jpg');
      expect(found.last.subtitle, '14 June 2026');
      expect(
        memoriesAt(items, now, hidden: {found.first.id}).map((m) => m.title),
        ['December last year', 'A busy day'],
      );
      // A whole year is worth a look from twelve pictures on.
      expect(
        memoriesAt(items, DateTime(2027, 3, 1)).map((m) => m.title),
        contains('2026'),
      );
      expect(
        memoriesAt(items, now).map((m) => m.title),
        isNot(contains('2025')),
      );
    });

    test('a range of days is said as shortly as it can be', () {
      String? of(DateTime a, DateTime b) => dateRange(a, b);
      expect(of(DateTime(2026, 8, 9), DateTime(2026, 8, 9)), '9 August 2026');
      expect(
        of(DateTime(2026, 8, 3), DateTime(2026, 8, 9)),
        '3 – 9 August 2026',
      );
      expect(
        of(DateTime(2026, 7, 28), DateTime(2026, 8, 3)),
        '28 July – 3 August 2026',
      );
      expect(
        of(DateTime(2025, 12, 30), DateTime(2026, 1, 2)),
        '30 December 2025 – 2 January 2026',
      );
      expect(dateRange(null, now), isNull);
    });

    test('days in a row, a weekend and last month\'s clips are memories', () {
      List<GalleryItem> on(int month, int day, int count) => [
        for (var i = 0; i < count; i++)
          _photo('p$month-$day-$i.jpg', date: DateTime(2026, month, day, 9, i)),
      ];
      final items = newestFirst([
        // Friday to Sunday, 7 to 9 August.
        ...on(8, 7, 4), ...on(8, 8, 4), ...on(8, 9, 4),
        // Saturday and Sunday, 13 and 14 June.
        ...on(6, 13, 3), ...on(6, 14, 3),
        // Two weekdays in a row are neither.
        ...on(5, 5, 6), ...on(5, 6, 6),
        for (var i = 1; i <= 3; i++)
          _clip('c$i.mp4', date: DateTime(2026, 11, i * 4)),
      ]);
      final found = {
        for (final memory in memoriesAt(items, now))
          memory.title: (memory.subtitle, memory.items.length),
      };
      expect(found['A few days'], ('7 – 9 August 2026', 12));
      expect(found['A weekend'], ('13 – 14 June 2026', 6));
      expect(found['November in clips'], ('2026', 3));
      final trip = memoriesAt(
        items,
        now,
      ).firstWhere((memory) => memory.title == 'A few days');
      expect(memoryName(trip), '7 – 9 August 2026');
      // Two weekdays by themselves are no weekend.
      expect(
        memoriesAt(
          newestFirst([...on(5, 5, 6), ...on(5, 6, 6)]),
          now,
        ).map((memory) => memory.title),
        isNot(contains('A weekend')),
      );
      // Every day for three weeks is not a trip.
      final daily = newestFirst([for (var d = 1; d <= 21; d++) ...on(4, d, 1)]);
      expect(memoriesAt(daily, now), isEmpty);
    });

    test('29 February is remembered on the 28th in other years', () {
      final items = [_photo('leap.jpg', date: DateTime(2024, 2, 29))];
      expect(onThisDay(items, DateTime(2026, 2, 28)), hasLength(1));
      expect(onThisDay(items, DateTime(2026, 3)), isEmpty);
      expect(onThisDay(items, DateTime(2028, 2, 28)), isEmpty);
      expect(onThisDay(items, DateTime(2028, 2, 29)), hasLength(1));
    });
  });

  group('screens', () {
    late LocalLibrary library;
    late ImageServices images;
    late VideoServices video;
    late GalleryServices gallery;
    late DeviceLibrary device;
    late Bin bin;
    late List<FakeVideoSession> sessions;
    late List<LibraryFile> acted;
    var actionsDone = true;

    Uri put(String path) {
      final file = File('${root.path}/$path')..createSync(recursive: true);
      file.writeAsBytesSync(File(_fixture).readAsBytesSync());
      return file.absolute.uri;
    }

    Future<void> open(
      WidgetTester tester, {
      Size size = const Size(412, 892),
      VoidCallback? onBin,
      VoidCallback? onHaven,
      DeviceLibrary? withDevice,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      library = LocalLibrary();
      bin = Bin();
      sessions = [];
      acted = [];
      images = ImageServices.inMemory(bin: bin);
      video = VideoServices.inMemory(
        bin: bin,
        createSession: (file, decoder) {
          final session = FakeVideoSession(
            file,
            decoder,
            duration: const Duration(seconds: 20),
          );
          sessions.add(session);
          return session;
        },
      );
      gallery = GalleryServices();
      if (withDevice == null) {
        final own = DeviceLibrary(android: false);
        addTearDown(own.dispose);
        device = own;
      } else {
        device = withDevice;
      }
      await images.store.addFolder(root.path);
      await video.store.addVideoFolder(root.path);
      images.library(library: library);
      video.library(library: library);
      await tester.runAsync(() async {
        await images.loadedLibrary!.reload();
        await video.loadedLibrary!.reload();
      });
      await tester.pumpWidget(
        ImageScope(
          services: images,
          child: VideoScope(
            services: video,
            child: GalleryScope(
              services: gallery,
              child: MaterialApp(
                home: GalleryScreen(
                  now: now,
                  host: GalleryHost(
                    library: library,
                    device: device,
                    onBin: onBin,
                    onHaven: onHaven,
                    onBatch: (files) async {
                      acted = files;
                      return actionsDone;
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    setUp(() {
      actionsDone = true;
      put('DCIM/Camera/IMG_20261224_090000.png');
      put('DCIM/Camera/VID_20261224_100000.mp4');
      put('DCIM/Camera/IMG_20261223_090000.png');
      put('DCIM/Camera/IMG_20241224_090000.png');
      put('DCIM/Screenshots/Screenshot_20261224-110000.png');
      put('Trips/IMG_20260501_090000.png');
    });

    Finder cell(String label) => find.bySemanticsLabel(RegExp('^$label'));

    testWidgets('shows the camera by day, and what was on this day', (
      tester,
    ) async {
      await open(tester);
      expect(find.text('Today'), findsOneWidget);
      expect(find.text('Yesterday'), findsOneWidget);
      expect(find.text('24 December 2024'), findsOneWidget);
      expect(cell('Clip, 24 December 2026'), findsOneWidget);
      expect(cell('Photo, 24 December 2026'), findsOneWidget);
      expect(find.text('On this day'), findsOneWidget);
      expect(find.text('2 years ago'), findsOneWidget);
      expect(cell('Photo, 1 May 2026'), findsNothing);

      await tester.runAsync(
        () => gallery.store.addFolder('${root.path}/Trips'),
      );
      await tester.pump();
      expect(cell('Photo, 1 May 2026'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('says so when the camera is left out, and every picture '
        'sounds different', (tester) async {
      final semantics = tester.ensureSemantics();
      put('DCIM/Camera/IMG_20261224_090000_1.png');
      await open(tester);
      expect(cell('Photo, 24 December 2026, 09:00, IMG_'), findsNWidgets(2));
      expect(cell('Clip, 24 December 2026, 10:00'), findsOneWidget);
      expect(find.text('The camera is left out'), findsNothing);
      await tester.runAsync(() async {
        await gallery.store.addFolder('${root.path}/Trips');
        await gallery.store.setCamera(false);
      });
      await tester.pumpAndSettle();
      expect(
        find.text('Showing only 1 folder. Tap to choose.'),
        findsOneWidget,
      );
      await tester.tap(find.text('The camera is left out'));
      await tester.pumpAndSettle();
      expect(find.text('What Gallery shows'), findsOneWidget);
      semantics.dispose();
    });

    test('a storage is not called by its number', () {
      expect(folderTitle('/storage/emulated/0'), 'Phone storage');
      expect(folderTitle('/storage/EF9E-F268'), 'Memory card');
      expect(folderTitle('/storage/emulated/0/Pictures'), 'Pictures');
      expect(folderName('/storage/emulated/0'), 'Phone storage');
      expect(imageFolderName('/storage/emulated/0'), 'Phone storage');
    });

    testWidgets('leaves out what is in the bin or in Haven', (tester) async {
      await open(tester);
      expect(cell('Clip'), findsOneWidget);
      bin.isElsewhere = (uri) => uri.path.contains('VID_');
      await tester.runAsync(video.loadedLibrary!.reload);
      await tester.pump();
      expect(cell('Clip'), findsNothing);
      expect(cell('Photo, 24 December 2026'), findsOneWidget);
    });

    testWidgets('selects by picture and by day, and Back ends it', (
      tester,
    ) async {
      await open(tester);
      await tester.longPress(cell('Photo, 24 December 2026'));
      await tester.pump();
      expect(find.text('1 selected'), findsOneWidget);
      await tester.tap(find.text('2 years ago'), warnIfMissed: false);
      await tester.pump();
      expect(find.byType(GalleryScreen), findsOneWidget);
      expect(find.byType(ImageViewerScreen), findsNothing);
      await tester.tap(find.byTooltip('Select Today'));
      await tester.pump();
      expect(find.text('2 selected'), findsOneWidget);
      await tester.tap(find.text('Actions'));
      await tester.pumpAndSettle();
      expect(
        [for (final file in acted) file.details.name],
        ['VID_20261224_100000.mp4', 'IMG_20261224_090000.png'],
      );
      expect(find.textContaining('selected'), findsNothing);

      actionsDone = false;
      await tester.longPress(cell('Clip'));
      await tester.pump();
      await tester.tap(find.text('Actions'));
      await tester.pump();
      expect(find.text('1 selected'), findsOneWidget, reason: 'not done');
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(find.textContaining('selected'), findsNothing);
      expect(find.byType(GalleryScreen), findsOneWidget);
    });

    testWidgets('a clip plays in place and stops when the page changes', (
      tester,
    ) async {
      await open(tester);
      await tester.tap(cell('Clip'));
      await _settle(tester, () => video.playback.playing);
      await tester.pumpAndSettle();
      expect(find.byType(ClipPage), findsOneWidget);
      expect(find.byTooltip('Pause'), findsOneWidget);
      expect(find.textContaining('1 of 4'), findsOneWidget);
      expect(find.byTooltip('Rotate clockwise'), findsNothing);

      await tester.tap(find.byTooltip('Pause'));
      await tester.pumpAndSettle();
      expect(video.playback.playing, isFalse);
      await tester.tap(find.byTooltip('Play clip'));
      await tester.pumpAndSettle();
      expect(video.playback.playing, isTrue);

      await tester.fling(find.byType(PageView), const Offset(-300, 0), 1500);
      await tester.pumpAndSettle();
      expect(find.textContaining('2 of 4'), findsOneWidget);
      expect(find.byTooltip('Rotate clockwise'), findsOneWidget);
      expect(video.playback.active, isFalse);
      expect(sessions.single.disposed, isTrue);

      // Swiped to, a clip waits for a tap.
      await tester.fling(find.byType(PageView), const Offset(300, 0), 1500);
      await tester.pumpAndSettle();
      expect(sessions, hasLength(1));
      await tester.tap(find.byTooltip('Play clip'));
      await _settle(tester, () => video.playback.playing);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(ImageViewerScreen), findsNothing);
      expect(video.playback.active, isFalse, reason: 'closed with the viewer');
      expect(tester.takeException(), isNull);
    });

    testWidgets('a deleted clip leaves Gallery and Videos together', (
      tester,
    ) async {
      await open(tester);
      await tester.tap(cell('Clip'));
      await _settle(tester, () => video.playback.playing);
      await tester.tap(find.byTooltip('Delete…'));
      await tester.pumpAndSettle();
      expect(find.text('Delete this clip?'), findsOneWidget);
      await tester.tap(find.text('Move to bin'));
      await _settle(
        tester,
        () => find.textContaining('1 of 3').evaluate().isNotEmpty,
      );
      expect(bin.items.single.name, 'VID_20261224_100000.mp4');
      expect(video.playback.active, isFalse);
      await _settle(
        tester,
        () =>
            video.loadedLibrary!.items.isEmpty &&
            !video.loadedLibrary!.loading &&
            !images.loadedLibrary!.loading,
      );
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(cell('Clip'), findsNothing);
    });

    testWidgets('albums hold the camera, clips and added folders', (
      tester,
    ) async {
      await open(tester);
      await tester.tap(find.text('Collections'));
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('Camera, 4 items'), findsOneWidget);
      expect(find.bySemanticsLabel('Clips, 1 item'), findsOneWidget);
      expect(find.bySemanticsLabel('Favorites, 0 items'), findsOneWidget);

      await tester.tap(find.byTooltip('Choose folders'));
      await tester.pumpAndSettle();
      // A screenshot folder is not the camera, so it can be added like any.
      expect(
        find.widgetWithText(CheckboxListTile, 'Screenshots'),
        findsOneWidget,
      );
      await tester.tap(find.widgetWithText(CheckboxListTile, 'Trips'));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(200, 20));
      await tester.pumpAndSettle();
      final trips = find.widgetWithText(ListTile, 'Trips');
      expect(trips, findsOneWidget);

      await tester.ensureVisible(trips);
      await tester.pumpAndSettle();
      await tester.tap(trips);
      await tester.pumpAndSettle();
      expect(cell('Photo, 1 May 2026'), findsOneWidget);
      expect(cell('Clip'), findsNothing);
      await tester.tap(find.byTooltip('Album options'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Take out of Gallery'));
      await tester.pumpAndSettle();
      expect(find.byType(GalleryAlbumScreen), findsNothing);
      expect(trips, findsNothing);
      expect(
        File('${root.path}/Trips/IMG_20260501_090000.png').existsSync(),
        isTrue,
      );
    });

    /// Enough pictures that a month further down needs scrolling to.
    void putMonths() {
      for (var i = 0; i < 30; i++) {
        final day = '${i % 20 + 1}'.padLeft(2, '0');
        put('DCIM/Camera/IMG_202611${day}_0900${'$i'.padLeft(2, '0')}.png');
        put('DCIM/Camera/IMG_202603${day}_0900${'$i'.padLeft(2, '0')}.png');
        put('DCIM/Camera/IMG_202501${day}_0900${'$i'.padLeft(2, '0')}.png');
      }
    }

    testWidgets('a year opens its months, and a month all of its pictures', (
      tester,
    ) async {
      putMonths();
      await open(tester);
      await tester.tap(find.text('Years'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Select'), findsNothing);
      expect(find.byTooltip('Picture size'), findsNothing);
      expect(find.bySemanticsLabel('2026, 63 items'), findsOneWidget);

      await tester.tap(find.bySemanticsLabel('2025, 30 items'));
      await tester.pumpAndSettle();
      // The months start at the year chosen.
      expect(find.bySemanticsLabel('January 2025, 30 items'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('^December 2026')), findsNothing);

      await tester.tap(find.bySemanticsLabel('January 2025, 30 items'));
      await tester.pumpAndSettle();
      expect(find.text('20 January 2025'), findsOneWidget);
      expect(find.text('Today'), findsNothing);
      expect(find.byTooltip('Select'), findsOneWidget);
    });

    testWidgets('jumps to a date', (tester) async {
      putMonths();
      await open(tester);
      await tester.tap(find.byTooltip('Jump to date'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Switch to input'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '03/10/2026');
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.text('Tuesday, 10 March'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Tuesday, 10 March')).dy,
        lessThan(140),
      );
    });

    testWidgets(
      'keeps its place in All, and hides the switch while selecting',
      (tester) async {
        putMonths();
        await open(tester);
        double offset() => tester
            .state<ScrollableState>(
              find
                  .descendant(
                    of: find.byType(GalleryTimeline),
                    matching: find.byType(Scrollable),
                  )
                  .first,
            )
            .position
            .pixels;
        await tester.drag(find.byType(GalleryTimeline), const Offset(0, -900));
        await tester.pumpAndSettle();
        final left = offset();
        expect(left, greaterThan(400));
        await tester.tap(find.text('Months'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('All'));
        await tester.pumpAndSettle();
        expect(offset(), left);

        await tester.tap(find.byTooltip('Select'));
        await tester.pumpAndSettle();
        expect(find.text('Months'), findsNothing);
      },
    );

    Future<void> collections(WidgetTester tester) async {
      await tester.tap(find.text('Collections'));
      await tester.pumpAndSettle();
    }

    Finder card(String label) => find.bySemanticsLabel(label);

    Future<void> choose(WidgetTester tester, String item) async {
      await tester.tap(find.byTooltip('Album options'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(item));
      await tester.pumpAndSettle();
    }

    testWidgets('makes an album from chosen pictures, and names, covers, pins '
        'and deletes it', (tester) async {
      await open(tester);
      await collections(tester);
      await tester.tap(find.text('New album'));
      await tester.pumpAndSettle();
      expect(find.text('0 selected'), findsOneWidget);
      await tester.tap(find.byTooltip('Select Today'));
      await tester.pump();
      await tester.tap(find.text('Add to new album'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '  Lake  ');
      await tester.tap(find.text('Create'));
      await tester.pumpAndSettle();
      expect(library.collections, ['Lake']);
      expect(library.members('Lake'), hasLength(2));
      expect(find.byType(GalleryAlbumScreen), findsOneWidget);
      expect(cell('Photo, 24 December 2026'), findsOneWidget);
      expect(cell('Photo, 23 December 2026'), findsNothing);

      await choose(tester, 'Rename');
      await tester.enterText(find.byType(TextField), 'Summer');
      await tester.tap(find.widgetWithText(FilledButton, 'Rename'));
      await tester.pumpAndSettle();
      expect(library.collections, ['Summer']);
      expect(cell('Photo, 24 December 2026'), findsOneWidget);

      await choose(tester, 'Change cover');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(GalleryAlbumScreen), findsOneWidget);
      expect(find.textContaining('Tap the picture'), findsNothing);
      await choose(tester, 'Change cover');
      await tester.tap(cell('Photo, 24 December 2026'));
      await tester.pumpAndSettle();
      expect(find.byType(ImageViewerScreen), findsNothing);
      expect(find.textContaining('Tap the picture'), findsNothing);
      expect(gallery.store.cover('Summer')!.path, endsWith('_090000.png'));

      await choose(tester, 'Pin to top');
      expect(gallery.store.pinned, ['Summer']);
      await tester.pageBack();
      await tester.pumpAndSettle();
      // Among the pinned ones and among the albums.
      expect(card('Summer, 2 items'), findsNWidgets(2));

      // The pinned one is beyond the edge of a phone.
      await tester.tap(card('Summer, 2 items').last);
      await tester.pumpAndSettle();
      await tester.longPress(cell('Clip'));
      await tester.pump();
      await tester.tap(find.byTooltip('Remove from album'));
      await tester.pumpAndSettle();
      expect(library.members('Summer'), hasLength(1));
      expect(cell('Clip'), findsNothing);

      await choose(tester, 'Delete album');
      await tester.tap(find.widgetWithText(FilledButton, 'Delete album'));
      await tester.pumpAndSettle();
      expect(library.collections, isEmpty);
      expect(gallery.store.pinned, isEmpty);
      expect(gallery.store.cover('Summer'), isNull);
      expect(find.byType(GalleryAlbumScreen), findsNothing);
      expect(
        Directory('${root.path}/DCIM/Camera').listSync(),
        hasLength(4),
        reason: 'no file was touched',
      );
    });

    testWidgets('the title names the days on screen, and the viewer shows the '
        'date and a strip that goes to a picture', (tester) async {
      putMonths();
      await open(tester);
      await tester.pump();
      final range = find.textContaining(RegExp(r'2026$'));
      Finder inBar(Finder text) =>
          find.descendant(of: find.byType(AppBar), matching: text);
      expect(inBar(range), findsOneWidget);
      final first = tester.widget<Text>(inBar(range)).data;
      await tester.drag(find.byType(GalleryTimeline), const Offset(0, -1500));
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(inBar(find.textContaining(' – '))).data,
        isNot(first),
      );
      await tester.tap(find.text('Months'));
      await tester.pumpAndSettle();
      expect(inBar(range), findsNothing);
      await tester.tap(find.text('All'));
      await tester.pumpAndSettle();

      await tester.tap(find.byType(PictureCell).hitTestable().at(4));
      await tester.pumpAndSettle();
      expect(find.byType(ImageViewerScreen), findsOneWidget);
      // The date leads; the name is with the count below it.
      expect(
        find.textContaining(RegExp(r'^\d+ \w{3} 202\d, ')),
        findsOneWidget,
      );
      final where = find.textContaining(' of 94');
      final before = tester.widget<Text>(where).data!;
      expect(before, startsWith('IMG_'));
      final at = int.parse(RegExp(r'(\d+) of 94').firstMatch(before)![1]!);
      await tester.tap(find.bySemanticsLabel('Show ${at + 2} of 94'));
      await tester.pumpAndSettle();
      expect(find.textContaining('${at + 2} of 94'), findsOneWidget);
    });

    testWidgets('pictures from other apps are a switch in Choose folders, '
        'there only with All files access', (tester) async {
      const channel = MethodChannel('porta/test_gallery_device');
      final sent = <Object?>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        if (call.method == 'deviceIndexAppMedia') sent.add(call.arguments);
        return {'access': 'granted'};
      });
      final other = DeviceLibrary(android: false, channel: channel);
      addTearDown(other.dispose);
      await open(tester, withDevice: other);
      await tester.tap(find.byTooltip('Choose folders'));
      await tester.pumpAndSettle();
      expect(find.text('Pictures from other apps'), findsNothing);

      other.access = DeviceAccess.granted;
      other.notifyListeners();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Pictures from other apps'));
      await tester.pumpAndSettle();
      expect(sent, [
        {'include': true},
      ]);
    });

    testWidgets('the memory after one comes from what Gallery shows', (
      tester,
    ) async {
      // Enough for "A busy day" if screenshots counted, which Gallery leaves
      // out.
      for (var i = 0; i < 8; i++) {
        put('DCIM/Screenshots/Screenshot_20250305-11000$i.png');
      }
      await open(tester);
      await tester.tap(
        find.bySemanticsLabel('Featured memory: On this day, 2 years ago'),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(MemoryScreen), findsOneWidget);
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      expect(find.text('Next'), findsNothing);
      expect(find.byType(MemoryScreen), findsNothing);
    });

    testWidgets('an empty Gallery says when the camera is the reason', (
      tester,
    ) async {
      await open(tester);
      await tester.runAsync(() => gallery.store.setCamera(false));
      await tester.pumpAndSettle();
      expect(find.textContaining('The camera is left out'), findsOneWidget);
      expect(find.textContaining('from your camera appear here'), findsNothing);
      expect(find.text('Choose folders'), findsOneWidget);
    });

    testWidgets('a memory plays through, stops while held and can be hidden', (
      tester,
    ) async {
      put('DCIM/Camera/IMG_20241224_100000.png');
      await open(tester);
      await tester.tap(
        find.bySemanticsLabel('Featured memory: On this day, 2 years ago'),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(MemoryScreen), findsOneWidget);
      Finder shown(int i) => find.bySemanticsLabel('On this day, $i of 2');
      expect(shown(1), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await tester.pump();
      expect(shown(2), findsOneWidget);

      // Back with a tap near the left edge, on with one elsewhere.
      await tester.tapAt(const Offset(40, 450));
      await tester.pump();
      expect(shown(1), findsOneWidget);
      final finger = await tester.startGesture(const Offset(300, 450));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 20));
      expect(shown(1), findsOneWidget, reason: 'held');
      await finger.up();
      await tester.pump();
      expect(shown(1), findsOneWidget);
      await tester.tapAt(const Offset(300, 450));
      await tester.pump();
      expect(shown(2), findsOneWidget);
      // The end closes it.
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      expect(find.byType(MemoryScreen), findsNothing);

      await tester.tap(
        find.bySemanticsLabel('Featured memory: On this day, 2 years ago'),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.byTooltip('Hide this memory'));
      await tester.pumpAndSettle();
      expect(find.byType(MemoryScreen), findsNothing);
      expect(find.text('On this day'), findsNothing);
      expect(gallery.store.hidden, ['day:2024-12-24']);

      await collections(tester);
      await tester.scrollUntilVisible(
        find.text('Show hidden memories'),
        100,
        scrollable: find
            .descendant(
              of: find.byType(GalleryCollections),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Show hidden memories'));
      await tester.pumpAndSettle();
      expect(gallery.store.hidden, isEmpty);
    });

    testWidgets('a story can be favorited and kept as an album, and offers '
        'the next one', (tester) async {
      put('DCIM/Camera/IMG_20241224_100000.png');
      for (var i = 2; i < 8; i++) {
        put('DCIM/Camera/IMG_2025120${i}_100000.png');
      }
      await open(tester);
      await tester.tap(
        find.bySemanticsLabel('Featured memory: On this day, 2 years ago'),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      // The photo moves closer while it is shown.
      double scale() => tester
          .widgetList<Transform>(
            find.descendant(
              of: find.byType(MemoryScreen),
              matching: find.byType(Transform),
            ),
          )
          .map((t) => t.transform.getMaxScaleOnAxis())
          .reduce((a, b) => a > b ? a : b);
      final early = scale();
      expect(early, greaterThan(1));
      await tester.pump(const Duration(seconds: 2));
      expect(scale(), greaterThan(early));

      await tester.tap(find.byTooltip('Add to Favorites'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byTooltip('Remove from Favorites'), findsOneWidget);
      expect(library.favorites, hasLength(1));

      await tester.tap(find.byTooltip('Keep as album'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(library.collections, ['24 December 2024']);
      expect(library.members('24 December 2024'), hasLength(2));
      expect(find.byTooltip('Kept as an album'), findsOneWidget);

      // To the end: the next memory is offered, and plays.
      for (var i = 0; i < 2; i++) {
        await tester.tapAt(const Offset(300, 450));
        await tester.pump();
      }
      expect(find.text('Play next'), findsOneWidget);
      await tester.tap(find.text('Play next'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(MemoryScreen), findsOneWidget);
      expect(find.text('December last year'), findsOneWidget);
    });

    testWidgets('a clip in a memory holds still with the time', (tester) async {
      put('DCIM/Camera/VID_20241224_100000.mp4');
      for (var i = 2; i < 8; i++) {
        put('DCIM/Camera/IMG_2025120${i}_100000.png');
      }
      await open(tester);
      await tester.tap(
        find.bySemanticsLabel('Featured memory: On this day, 2 years ago'),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      // On to the clip, and held before it has loaded.
      await tester.tapAt(const Offset(300, 450));
      await tester.pump();
      await tester.tap(find.byTooltip('Pause'));
      await _settle(
        tester,
        () => video.playback.session?.status == PlaybackStatus.ready,
      );
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(video.playback.playing, isFalse, reason: 'held');
      await tester.tap(find.byTooltip('Play'));
      await _settle(tester, () => video.playback.playing);
      // The memory's time starts again with this frame.
      await tester.pump();

      // Longer than a memory gives a clip: it does not go on behind the end.
      await tester.pump(const Duration(seconds: 16));
      await tester.pump();
      expect(find.text('Play next'), findsOneWidget);
      expect(video.playback.playing, isFalse, reason: 'over');
    });

    testWidgets('a memory of one clip starts it again', (tester) async {
      put('DCIM/Camera/VID_20231224_100000.mp4');
      for (var i = 2; i < 8; i++) {
        put('DCIM/Camera/IMG_2025120${i}_100000.png');
      }
      await open(tester);
      await tester.tap(find.bySemanticsLabel('3 years ago, 1 item'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await _settle(tester, () => video.playback.playing);
      await tester.pump(const Duration(seconds: 16));
      await tester.pump();
      expect(video.playback.playing, isFalse);
      await tester.tap(find.text('Watch again'));
      await tester.pump();
      await tester.pump();
      expect(video.playback.playing, isTrue);
    });

    testWidgets('one memory is featured, changes its picture and is not '
        'listed twice', (tester) async {
      put('DCIM/Camera/IMG_20241224_100000.png');
      put('DCIM/Camera/IMG_20231224_100000.png');
      await open(tester);
      final card = find.byType(FeaturedMemory);
      Uri shown() => tester
          .widgetList<GalleryCover>(
            find.descendant(of: card, matching: find.byType(GalleryCover)),
          )
          .last
          .item
          .reference;
      final first = shown();
      await tester.pump(FeaturedMemory.every);
      await tester.pumpAndSettle();
      expect(shown(), isNot(first));
      // The other year is below it, this one only once.
      expect(find.text('2 years ago'), findsOneWidget);
      expect(find.bySemanticsLabel('3 years ago, 1 item'), findsOneWidget);
      await tester.tap(card);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(MemoryScreen), findsOneWidget);
    });

    testWidgets('the featured picture stays when less motion is asked for', (
      tester,
    ) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      put('DCIM/Camera/IMG_20241224_100000.png');
      await open(tester);
      Uri shown() => tester
          .widget<GalleryCover>(
            find.descendant(
              of: find.byType(FeaturedMemory),
              matching: find.byType(GalleryCover),
            ),
          )
          .item
          .reference;
      final first = shown();
      await tester.pump(FeaturedMemory.every);
      await tester.pumpAndSettle();
      expect(shown(), first);
    });

    testWidgets('every control has a name and is large enough to tap', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      put('DCIM/Camera/IMG_20231224_100000.png');
      await open(tester);
      Future<void> check() async {
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      }

      await check();
      await tester.tap(find.text('Months'));
      await tester.pumpAndSettle();
      await check();
      await collections(tester);
      await check();
      await tester.tap(find.byType(MemoryCard).first);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await check();
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Library'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('All'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(PictureCell).hitTestable().first);
      await tester.pumpAndSettle();
      await check();
      semantics.dispose();
    });

    for (final size in const [Size(320, 640), Size(740, 360)]) {
      testWidgets('nothing overflows with text twice as large at '
          '${size.width.toInt()}x${size.height.toInt()}', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        put('DCIM/Camera/IMG_20231224_100000.png');
        for (var i = 2; i < 8; i++) {
          put('DCIM/Camera/IMG_2025120${i}_100000.png');
        }
        await open(tester, size: size);
        expect(tester.takeException(), isNull, reason: 'library');
        await tester.tap(find.text('Months'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'months');
        await tester.tap(find.text('Years'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'years');
        await collections(tester);
        expect(tester.takeException(), isNull, reason: 'collections');
        await tester.ensureVisible(find.byType(MemoryCard).first);
        await tester.pumpAndSettle();
        await tester.tap(find.byType(MemoryCard).first);
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(tester.takeException(), isNull, reason: 'story');
        for (
          var i = 0;
          i < 25 && find.text('Play next').evaluate().isEmpty;
          i++
        ) {
          await tester.tapAt(Offset(size.width * .6, size.height / 2));
          await tester.pump();
        }
        expect(find.text('Play next'), findsOneWidget);
        expect(tester.takeException(), isNull, reason: 'end card');
      });
    }

    testWidgets('a story is still when less motion is asked for', (
      tester,
    ) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await open(tester);
      await tester.tap(
        find.bySemanticsLabel('Featured memory: On this day, 2 years ago'),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(
        find.descendant(
          of: find.byType(MemoryScreen),
          matching: find.byType(ClipRect),
        ),
        findsNothing,
      );
    });

    testWidgets('Collections lists memories and opens Clean up', (
      tester,
    ) async {
      await open(tester);
      await collections(tester);
      expect(find.text('Memories'), findsOneWidget);
      expect(find.bySemanticsLabel('On this day, 2 years ago'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Clean up pictures'),
        100,
        scrollable: find
            .descendant(
              of: find.byType(GalleryCollections),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Clean up pictures'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(CleanUpScreen), findsOneWidget);
    });

    testWidgets('the bin and Haven open without scrolling past the albums', (
      tester,
    ) async {
      var bins = 0, havens = 0;
      await open(tester, onBin: () => bins++, onHaven: () => havens++);
      for (var i = 0; i < 8; i++) {
        await library.createCollection('Album $i');
      }
      await collections(tester);
      expect(find.text('Choose folders').hitTestable(), findsOneWidget);
      await tester.tap(find.text('Bin'));
      await tester.tap(find.text('Haven'));
      expect((bins, havens), (1, 1));
    });

    testWidgets('a collection of other files is not an album, and one with a '
        'picture from elsewhere is', (tester) async {
      await open(tester);
      LibraryFile file(String path) => LibraryFile(
        File('${root.path}/$path').absolute.uri,
        FileDetails(name: path.split('/').last, byteLength: 1),
      );
      await library.createCollection('Papers');
      await library.setMembership(
        [file('notes.pdf')],
        collection: 'Papers',
        include: true,
      );
      await library.createCollection('Away');
      await library.setMembership(
        [file('Trips/IMG_20260501_090000.png'), file('notes.pdf')],
        collection: 'Away',
        include: true,
      );
      await collections(tester);
      expect(card('Away, 1 item'), findsOneWidget);
      expect(find.text('Papers'), findsNothing);

      await tester.tap(card('Away, 1 item'));
      await tester.pumpAndSettle();
      expect(cell('Photo, 1 May 2026'), findsOneWidget);
      await choose(tester, 'Delete album');
      expect(find.textContaining('also lists 1 other file,'), findsOneWidget);
    });

    testWidgets('fits a phone on its side and a wide window', (tester) async {
      for (final size in const [Size(740, 360), Size(1400, 900)]) {
        await open(tester, size: size);
        expect(find.text('Today'), findsOneWidget);
        expect(tester.takeException(), isNull, reason: '$size');
        for (final time in ['Months', 'Years', 'All']) {
          await tester.tap(find.text(time));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: '$size $time');
        }
        await tester.tap(find.text('Collections'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: '$size collections');
        await tester.pumpWidget(const SizedBox());
      }
    });
  });

  testWidgets('clips scrolled past do not hold up the ones on screen', (
    tester,
  ) async {
    const channel = MethodChannel('porta/video');
    final asked = <String>[];
    final waiting = <Completer<String?>>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) {
      if (call.method != 'thumbnail') return null;
      asked.add(((call.arguments as Map)['uri'] as String).split('/').last);
      waiting.add(Completer<String?>());
      return waiting.last.future;
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    final video = VideoServices.inMemory(
      platform: VideoPlatform(android: true),
    );
    Future<void> show(Iterable<int> clips) => tester.pumpWidget(
      VideoScope(
        services: video,
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Column(
            children: [
              for (final i in clips)
                Expanded(
                  key: ValueKey(i),
                  child: ClipCover(clip: _clip('$i.mp4').clip!),
                ),
            ],
          ),
        ),
      ),
    );
    await show([1, 2, 3, 4, 5]);
    expect(asked, ['1.mp4', '2.mp4']);
    await show([6, 7]);
    for (var i = 0; i < 4; i++) {
      if (i < waiting.length) waiting[i].complete(null);
      await tester.pump();
      await tester.pump();
    }
    expect(asked, ['1.mp4', '2.mp4', '7.mp4', '6.mp4']);
  });

  group('timeline', () {
    late GalleryStore store;
    late PictureSelection selection;

    Future<void> show(WidgetTester tester) async {
      tester.view.physicalSize = const Size(412, 892);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      store = GalleryStore();
      selection = PictureSelection();
      final items = [
        for (var i = 0; i < 3000; i++)
          _photo('$i.png', date: DateTime(2026, 12, 24 - i ~/ 5, 12)),
      ];
      await tester.pumpWidget(
        ImageScope(
          services: ImageServices.inMemory(),
          child: MaterialApp(
            home: Scaffold(
              body: GalleryTimeline(
                items: items,
                library: LocalLibrary(),
                store: store,
                selection: selection,
                now: now,
                onOpen: (_) {},
                onRefresh: () async {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    double offset(WidgetTester tester) => tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position
        .pixels;

    testWidgets('the handle reaches the far end and names the month', (
      tester,
    ) async {
      await show(tester);
      final handle = find.byKey(const ValueKey('place handle'));
      final finger = await tester.startGesture(tester.getCenter(handle));
      await finger.moveBy(const Offset(0, 30));
      await finger.moveBy(const Offset(0, 400));
      await tester.pump();
      expect(find.textContaining(RegExp(r'^\w+ 202[56]$')), findsOneWidget);
      await finger.moveBy(const Offset(0, 900));
      await tester.pump();
      final position = tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;
      expect(position.pixels, position.maxScrollExtent);
      await finger.up();
      await tester.pump();
      expect(find.bySemanticsLabel(RegExp('^Photo')), findsWidgets);
    });

    testWidgets('pinching changes the size and keeps the place', (
      tester,
    ) async {
      await show(tester);
      tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position
          .jumpTo(20000);
      await tester.pump();
      String top() => tester
          .widgetList<Semantics>(find.bySemanticsLabel(RegExp('^Photo')))
          .map((s) => s.properties.label)
          .whereType<String>()
          .first;
      final before = top();
      final a = await tester.startGesture(const Offset(150, 400), pointer: 1);
      final b = await tester.startGesture(const Offset(250, 400), pointer: 2);
      await tester.pump();
      for (var i = 0; i < 8; i++) {
        await b.moveBy(const Offset(6, 0));
        await tester.pump();
      }
      await a.up();
      await b.up();
      await tester.pump();
      expect(store.density, 0);
      expect(offset(tester), isNot(20000));
      expect(top(), before);
      expect(selection.active, isFalse);
    });
  });
}
