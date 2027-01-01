import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/features/bin/bin.dart';
import 'package:porta/features/device_library/device_library.dart';
import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/files/file_router.dart';
import 'package:porta/features/images/data/image_library.dart';
import 'package:porta/features/images/data/image_platform.dart';
import 'package:porta/features/images/data/image_store.dart';
import 'package:porta/features/images/domain/image_item.dart';
import 'package:porta/features/images/image_services.dart';
import 'package:porta/features/images/image_thumbnail.dart';
import 'package:porta/features/images/image_viewer_screen.dart';
import 'package:porta/features/images/images_workspace.dart';
import 'package:porta/features/images/zoomable_image.dart';
import 'package:porta/shared/keep_awake.dart';
import 'package:porta/shared/cover_card.dart';
import 'package:porta/shared/picture_timeline.dart';
import 'package:porta/features/library/local_library.dart';

const _fixture = 'test/fixtures/images/sample.png';

class _Dates extends ImagePlatform {
  _Dates(this.dates) : super(android: false);

  final Map<String, String> dates;
  final asked = <String>[];

  @override
  Future<List<String>?> datesTaken(List<Uri> references) async {
    final names = [for (final uri in references) uri.pathSegments.last];
    asked.addAll(names);
    return [for (final name in names) dates[name] ?? ''];
  }
}

ImageItem _item(String name, {DateTime? modified, int? bytes = 10}) =>
    ImageItem(
      reference: Uri.file('/pictures/$name'),
      details: FileDetails(name: name, byteLength: bytes),
      folder: '/pictures',
      modified: modified,
    );

/// A 24-bit BMP of [width] by [height] in one colour.
Uint8List _bmp(int width, int height) {
  final row = (width * 3 + 3) ~/ 4 * 4;
  final bytes = Uint8List(54 + row * height)..fillRange(54, 54, 0);
  ByteData.sublistView(bytes)
    ..setUint16(0, 0x424D)
    ..setUint32(2, bytes.length, Endian.little)
    ..setUint32(10, 54, Endian.little)
    ..setUint32(14, 40, Endian.little)
    ..setInt32(18, width, Endian.little)
    ..setInt32(22, height, Endian.little)
    ..setUint16(26, 1, Endian.little)
    ..setUint16(28, 24, Endian.little);
  return bytes..fillRange(54, bytes.length, 0x66);
}

/// Lets real file reads and decodes finish between frames.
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
  late Directory root;
  setUp(() => root = Directory.systemTemp.createTempSync('porta-images-'));
  tearDown(() => root.deleteSync(recursive: true));

  group('order and months', () {
    final items = [
      _item('b.jpg', modified: DateTime(2024, 5, 3), bytes: 30),
      // Copied later, but its name says when it was taken.
      _item('IMG_20230110_090000.jpg', modified: DateTime(2025), bytes: 10),
      _item('none.jpg', bytes: 20),
      _item('a.jpg', modified: DateTime(2024, 5, 20), bytes: 40),
    ];
    List<String> names(List<ImageSection> sections) => [
      for (final section in sections)
        for (final item in section.items) item.name,
    ];

    test('by size, a picture of unknown size comes last both ways', () {
      final sized = [
        _item('unknown.jpg', bytes: null),
        _item('one.jpg', bytes: 1),
      ];
      for (final descending in [false, true]) {
        expect(
          names(arrangeImages(sized, ImageSort.size, descending: descending))
              .last,
          'unknown.jpg',
        );
      }
    });

    test('by date: newest month first, pictures without a date last', () {
      final sections = arrangeImages(items, ImageSort.date, descending: true);
      expect(
        [for (final section in sections) section.title],
        ['May 2024', 'January 2023', 'No date'],
      );
      expect(names(sections), [
        'a.jpg',
        'b.jpg',
        'IMG_20230110_090000.jpg',
        'none.jpg',
      ]);
      expect(names(arrangeImages(items, ImageSort.date, descending: false)), [
        'IMG_20230110_090000.jpg',
        'b.jpg',
        'a.jpg',
        'none.jpg',
      ]);
    });

    test('by name and size, in one group without a heading', () {
      final byName = arrangeImages(items, ImageSort.name, descending: false);
      expect(byName.single.title, isNull);
      expect(names(byName).take(2), ['a.jpg', 'b.jpg']);
      expect(names(arrangeImages(items, ImageSort.size, descending: true)), [
        'a.jpg',
        'b.jpg',
        'none.jpg',
        'IMG_20230110_090000.jpg',
      ]);
    });
  });

  test('the camera date wins over the name, and the name over the file', () {
    final item = _item('IMG_20230110_090000.jpg', modified: DateTime(2025));
    expect(item.date, DateTime(2023, 1, 10, 9));
    expect(item.withTaken(DateTime(2022, 6, 1)).date, DateTime(2022, 6, 1));
    expect(_item('x.jpg', modified: DateTime(2025)).date, DateTime(2025));
  });

  test('dates are read once per version of a file', () async {
    final store = ImageStore();
    await store.addFolder('/pictures');
    var modified = DateTime(2025);
    final platform = _Dates({'a.jpg': '2020:02:29 10:11:12'});
    final library = ImageLibrary(
      store: store,
      library: LocalLibrary(),
      platform: platform,
      listFolder: (_) => Stream.fromIterable([
        _item('a.jpg', modified: modified),
        _item('b.jpg', modified: modified),
        _item('drawing.png', modified: modified),
      ]),
    );
    Future<void> reload() async {
      await library.reload();
      await pumpEventQueue();
    }

    await reload();
    expect(platform.asked, ['a.jpg', 'b.jpg'], reason: 'PNG holds no date');
    final a = Uri.file('/pictures/a.jpg');
    expect(library.item(a)!.taken, DateTime(2020, 2, 29, 10, 11, 12));
    expect(library.items.first.taken, isNotNull);

    await reload();
    expect(platform.asked, hasLength(2), reason: 'already known');
    expect(library.item(a)!.taken, isNotNull);

    modified = DateTime(2026);
    await reload();
    expect(platform.asked, hasLength(4), reason: 'the files changed');
  });

  test('the device index is asked for large pages, until the last', () async {
    const channel = MethodChannel('test/images-index');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final asked = <(Object?, Object?)>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'deviceIndexPage') return null;
      final arguments = call.arguments as Map;
      final offset = arguments['offset'] as int;
      asked.add((offset, arguments['limit']));
      return {
        'items': [
          for (var i = offset; i < (offset == 0 ? 500 : 620); i++)
            {
              'uri': 'file:///p/$i.png',
              'name': '$i.png',
              'bytes': 1,
              'parent': '/p',
              'volume': 'Internal',
              'modified': 1,
            },
        ],
        'hasMore': offset == 0,
        'pageSize': 500,
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final device = DeviceLibrary(android: true, channel: channel)
      ..access = DeviceAccess.granted;
    addTearDown(device.dispose);
    final library = ImageLibrary(
      store: ImageStore(),
      library: LocalLibrary(),
      device: device,
      platform: _Dates({}),
    );
    await library.reload();
    expect(asked, [(0, 500), (500, 500)]);
    expect(library.items, hasLength(620));
  });

  test('a file opened once and deleted since is not listed', () async {
    final here = File('${root.path}/here.png')..createSync();
    final known = LocalLibrary();
    for (final uri in [
      here.absolute.uri,
      Uri.file('${root.path}/gone.png'),
      Uri.parse('content://picker/7'),
    ]) {
      await known.record(
        LibraryFile(
          uri,
          FileDetails(
            name: uri.isScheme('file') ? uri.pathSegments.last : 'picked.png',
          ),
        ),
      );
    }
    final library = ImageLibrary(store: ImageStore(), library: known);
    await library.reload();
    expect(
      {for (final item in library.items) item.name},
      {'here.png', 'picked.png'},
    );
    expect(library.isMissing(Uri.file('${root.path}/gone.png')), isTrue);
    expect(library.isMissing(here.absolute.uri), isFalse);
  });

  test('a scan in progress does not empty the list', () async {
    const channel = MethodChannel('test/images-partial');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final paths = <String>[
      for (final name in ['a', 'b', 'c', 'd'])
        (File(
          '${root.path}/${name == 'd' ? 'out/' : ''}$name.png',
        )..createSync(recursive: true)).path,
    ];
    var reached = paths;
    var partial = false;
    var broken = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'deviceIndexPage') return null;
      if (broken) throw PlatformException(code: 'index_unavailable');
      return {
        'items': [
          for (final path in reached)
            {
              'uri': '${Uri.file(path)}',
              'name': path.split('/').last,
              'bytes': 1,
              'parent': root.path,
              'modified': 1,
            },
        ],
        'partial': partial,
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final device = DeviceLibrary(android: true, channel: channel)
      ..access = DeviceAccess.granted;
    addTearDown(device.dispose);
    final library = ImageLibrary(
      store: ImageStore(),
      library: LocalLibrary(),
      device: device,
      platform: _Dates({}),
    );
    Set<String> names() => {for (final item in library.items) item.name};
    await library.reload();
    expect(names(), {'a.png', 'b.png', 'c.png', 'd.png'});

    // The scan has only reached a; c was deleted and out/ is now left out.
    File(paths[2]).deleteSync();
    device.excluded = ['${root.path}/out'];
    reached = [paths[0]];
    partial = true;
    await library.reload();
    expect(names(), {'a.png', 'b.png'});

    broken = true;
    await library.reload();
    expect(names(), {'a.png', 'b.png'}, reason: 'the index could not be read');

    // A finished scan has the last word.
    broken = partial = false;
    await library.reload();
    expect(names(), {'a.png'});
  });

  testWidgets('a photo over 2 MiB gets a real thumbnail', (tester) async {
    final file = File('${root.path}/large.bmp')
      ..writeAsBytesSync(_bmp(1200, 900));
    expect(file.lengthSync(), greaterThan(2 * 1024 * 1024));
    await tester.pumpWidget(
      MaterialApp(
        home: ImageThumbnail(
          file: LibraryFile(file.uri, const FileDetails(name: 'large.bmp')),
        ),
      ),
    );
    final picture = find.byType(RawImage);
    await _settle(tester, () => picture.evaluate().isNotEmpty);
    final image = tester.widget<RawImage>(picture).image!;
    // Small in memory: the short edge is 320.
    expect((image.width, image.height), (427, 320));
    // It came after the tile was drawn, so it fades in.
    final fade = find.ancestor(of: picture, matching: find.byType(Opacity));
    expect(tester.widget<Opacity>(fade).opacity, lessThan(1));
    await tester.pumpAndSettle();
    expect(tester.widget<Opacity>(fade).opacity, 1);
  });

  testWidgets('a fling does not ask for the pictures it flies past', (
    tester,
  ) async {
    const channel = MethodChannel('test/fling');
    final asked = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      asked.add((call.arguments as Map)['uri'] as String);
      return null;
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    await tester.pumpWidget(
      ImageScope(
        services: ImageServices(
          store: ImageStore(),
          bin: Bin(),
          platform: ImagePlatform(android: true, channel: channel),
        ),
        child: MaterialApp(
          home: ListView.builder(
            itemExtent: 100,
            itemCount: 2000,
            itemBuilder: (_, index) => ImageThumbnail(
              file: LibraryFile(
                Uri.file('/s/$index.jpg'),
                FileDetails(name: '$index.jpg'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    asked.clear();
    await tester.fling(find.byType(ListView), const Offset(0, -500), 20000);
    await tester.pumpAndSettle();
    final at = tester.state<ScrollableState>(find.byType(Scrollable)).position;
    final top = at.pixels ~/ 100;
    expect(top, greaterThan(40));
    // What it stopped on is asked for, and little of what went by.
    expect(asked.any((uri) => uri.endsWith('/${top + 2}.jpg')), isTrue);
    expect(asked.length, lessThan(top / 2));
  });

  testWidgets('a damaged picture ends in an icon, not an error', (
    tester,
  ) async {
    final file = File('${root.path}/bad.jpg')..writeAsStringSync('nonsense');
    await tester.pumpWidget(
      MaterialApp(
        home: ImageThumbnail(
          file: LibraryFile(file.uri, const FileDetails(name: 'bad.jpg')),
        ),
      ),
    );
    await _settle(
      tester,
      () => find.byIcon(Icons.broken_image_outlined).evaluate().isNotEmpty,
    );
    expect(tester.takeException(), isNull);
  });

  group('screens', () {
    late LocalLibrary library;
    late ImageServices services;
    late List<LibraryFile> files;

    /// Three copies of a picture, the services that list them, and [home].
    Future<void> open(
      WidgetTester tester,
      Widget Function() home, {
      Size size = const Size(412, 892),
      ImagePlatform? platform,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      library = LocalLibrary();
      services = ImageServices(
        store: ImageStore(),
        bin: Bin(),
        platform: platform,
      );
      files = [
        for (final name in ['one.png', 'two.png', 'three.png'])
          LibraryFile(
            (File(_fixture).copySync('${root.path}/$name')).absolute.uri,
            FileDetails(name: name, byteLength: 100),
          ),
      ];
      await services.store.addFolder(root.path);
      services.library(library: library);
      await tester.runAsync(services.loadedLibrary!.reload);
      await tester.pumpWidget(
        ImageScope(
          services: services,
          child: MaterialApp(home: home()),
        ),
      );
      await tester.pump();
    }

    ImageViewerScreen viewer(int index) => ImageViewerScreen(
      file: SelectedFile(
        details: files[index].details,
        access: LocalFileAccess(files[index].reference.toFilePath()),
        reference: files[index].reference,
      ),
      format: ImageFormat.png,
      gallery: ImageGallery(files, index),
    );

    bool shows(String text) => find.textContaining(text).evaluate().isNotEmpty;

    testWidgets('a drawing is not given a size in pixels', (tester) async {
      final drawing = File('${root.path}/drawing.svg')
        ..writeAsStringSync(
          '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 400 300">'
          '<rect width="400" height="300" fill="#c33"/></svg>',
        );
      await open(
        tester,
        () => ImageViewerScreen(
          file: SelectedFile(
            details: const FileDetails(name: 'drawing.svg', byteLength: 120),
            access: LocalFileAccess(drawing.path),
            reference: drawing.absolute.uri,
          ),
          format: ImageFormat.svg,
        ),
      );
      bool read() => tester
          .widgetList<IconButton>(find.byType(IconButton))
          .any(
            (button) => button.tooltip == 'Edit' && button.onPressed != null,
          );
      await _settle(tester, read);
      expect(read(), isTrue);
      expect(shows('3072'), isFalse);
      await tester.tap(find.byTooltip('File information'));
      await tester.pumpAndSettle();
      expect(shows('A drawing, sharp at any size'), isTrue);
      expect(shows('pixels'), isFalse);
    });

    testWidgets('the next picture follows the finger', (tester) async {
      await open(tester, () => viewer(0));
      await _settle(tester, () => shows('1 of 3  ·  PNG  ·  96 × 64'));

      final centre = tester.getCenter(find.byType(PageView));
      final finger = await tester.startGesture(centre);
      await finger.moveBy(const Offset(-40, 0));
      await finger.moveBy(const Offset(-100, 0));
      await tester.pump();
      final page = tester.widget<PageView>(find.byType(PageView));
      expect(page.controller!.page, inExclusiveRange(.1, .5));
      await finger.up();
      await tester.pumpAndSettle();
      await tester.fling(find.byType(PageView), const Offset(-300, 0), 1500);
      await tester.pumpAndSettle();
      await _settle(tester, () => shows('2 of 3  ·  PNG'));
      expect(find.text('two.png'), findsOneWidget);
    });

    testWidgets('a zoomed picture moves instead of the pages', (tester) async {
      await open(tester, () => viewer(0));
      await _settle(tester, () => shows('96 × 64'));
      tester
          .state<ZoomableImageState>(find.byType(ZoomableImage).first)
          .zoomBy(3);
      await tester.pump();
      await tester.fling(find.byType(PageView), const Offset(-300, 0), 1500);
      await tester.pumpAndSettle();
      expect(shows('1 of 3'), isTrue);
    });

    testWidgets('dragging down closes the viewer', (tester) async {
      await open(
        tester,
        () => Builder(
          builder: (context) => TextButton(
            onPressed: () =>
                Navigator.of(context)
                    .push(MaterialPageRoute<void>(builder: (_) => viewer(1))),
            child: const Text('open'),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await _settle(tester, () => shows('2 of 3  ·  PNG'));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(PageView), const Offset(0, 60));
      await tester.pumpAndSettle();
      expect(find.byType(ImageViewerScreen), findsOneWidget, reason: 'short');
      await tester.drag(find.byType(PageView), const Offset(0, 260));
      await tester.pumpAndSettle();
      expect(find.byType(ImageViewerScreen), findsNothing);
    });

    testWidgets('deleting bins the file and shows a neighbour', (tester) async {
      await open(tester, () => viewer(2));
      await _settle(tester, () => shows('3 of 3  ·  PNG'));
      await tester.tap(find.byTooltip('Delete…'));
      await tester.pumpAndSettle();
      expect(find.text('Delete this image?'), findsOneWidget);
      await tester.tap(find.text('Move to bin'));
      await _settle(tester, () => shows('2 of 2'));
      expect(
        tester.widget<PageView>(find.byType(PageView)).controller!.page,
        1,
      );
      expect(find.text('two.png'), findsOneWidget);
      expect(services.bin.items.single.name, 'three.png');
      expect(File.fromUri(files[2].reference).existsSync(), isFalse);
    });

    testWidgets('long press selects in the grid and offers actions', (
      tester,
    ) async {
      final device = DeviceLibrary(android: false);
      addTearDown(device.dispose);
      List<LibraryFile>? chosen;
      List<LibraryFile>? among;
      await open(
        tester,
        () => ImagesWorkspace(
          library: library,
          device: device,
          onOpen: (_) {},
          onOpenIn: (_, list) => among = list,
          onBatch: (files) async {
            chosen = files;
            return true;
          },
          onPick: () {},
          onMenu: (_) {},
          onSettings: () {},
          onStorage: null,
        ),
      );
      expect(find.byType(PictureTimeline<ImageItem>), findsOneWidget);
      final one = find.bySemanticsLabel('one.png');
      await tester.tap(one);
      expect(among, hasLength(3), reason: 'the viewer gets the whole list');

      await tester.longPress(one);
      await tester.pump();
      await tester.tap(find.bySemanticsLabel('two.png'));
      await tester.pumpAndSettle();
      expect(find.text('2 selected'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Actions'));
      await tester.pumpAndSettle();
      expect(
        {for (final file in chosen!) file.details.name},
        {'one.png', 'two.png'},
      );
      expect(find.text('2 selected'), findsNothing);
    });

    group('finding pictures', () {
      late DeviceLibrary device;
      List<LibraryFile>? chosen;
      List<LibraryFile>? among;

      ImagesWorkspace workspace() => ImagesWorkspace(
        library: library,
        device: device,
        onOpen: (_) {},
        onOpenIn: (_, list) => among = list,
        onBatch: (files) async {
          chosen = files;
          return true;
        },
        onPick: () {},
        onMenu: (_) {},
        onSettings: () {},
        onStorage: null,
      );

      /// The screen over real files, one in each of [paths].
      Future<void> openWith(WidgetTester tester, List<String> paths) async {
        device = DeviceLibrary(android: false);
        addTearDown(device.dispose);
        for (final path in paths) {
          final file = File('${root.path}/$path')
            ..parent.createSync(recursive: true);
          File(_fixture).copySync(file.path);
        }
        await open(tester, workspace);
      }

      testWidgets('one tap shows one kind, and Back returns', (tester) async {
        await openWith(tester, [
          'DCIM/Camera/IMG_1.png',
          'Screenshots/Screenshot_2.png',
        ]);
        expect(find.widgetWithText(ActionChip, 'Camera'), findsOneWidget);
        expect(
          find.widgetWithText(ActionChip, 'GIFs'),
          findsNothing,
          reason: 'there are none',
        );
        await tester.tap(find.widgetWithText(ActionChip, 'Screenshots'));
        await tester.pumpAndSettle();
        expect(find.text('Screenshots · 1'), findsOneWidget);
        expect(find.bySemanticsLabel('IMG_1.png'), findsNothing);
        await tester.tap(find.bySemanticsLabel('Screenshot_2.png'));
        expect(among, hasLength(1));

        await tester.longPress(find.bySemanticsLabel('Screenshot_2.png'));
        await tester.pump();
        expect(find.text('1 selected'), findsOneWidget);
        expect(
          find.byTooltip('Select none'),
          findsOneWidget,
          reason: 'only what is shown counts',
        );
        await tester.binding.handlePopRoute();
        await tester.pump();
        expect(find.text('Screenshots · 1'), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.bySemanticsLabel('IMG_1.png'), findsOneWidget);
      });

      testWidgets('an empty Favorites says so, and every format can be '
          'filtered', (tester) async {
        await openWith(tester, ['a.png', 'b.tga', 'c.ppm']);
        await tester.tap(find.widgetWithText(ActionChip, 'Favorites'));
        await tester.pumpAndSettle();
        expect(find.text('No favorite images yet.'), findsOneWidget);
        expect(find.text('No images here yet.'), findsNothing);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('Search images'));
        await tester.pumpAndSettle();
        for (final format in ['All formats', 'PNG', 'TGA', 'PNM']) {
          expect(find.widgetWithText(FilterChip, format), findsOneWidget);
        }
        await tester.tap(find.widgetWithText(FilterChip, 'PNM'));
        await tester.pumpAndSettle();
        expect(find.text('1 found'), findsOneWidget);
      });

      testWidgets('folders show their newest picture and open', (tester) async {
        await openWith(tester, [
          'Zoo/z.png',
          'DCIM/Camera/a.png',
          'DCIM/Camera/b.png',
        ]);
        await tester.tap(find.widgetWithText(Tab, 'Folders'));
        await tester.pumpAndSettle();
        final cards = tester
            .widgetList<CoverCard>(find.byType(CoverCard))
            .toList();
        expect(cards.first.title, 'Camera');
        expect(cards.first.detail, matches(RegExp(r'^2 images · \d')));
        expect(cards.last.title, 'Zoo');
        expect(find.byType(ImageThumbnail), findsNWidgets(cards.length));
        await tester.tap(find.widgetWithText(CoverCard, 'Camera'));
        await tester.pumpAndSettle();
        expect(find.bySemanticsLabel('a.png'), findsOneWidget);
        expect(find.bySemanticsLabel('z.png'), findsNothing);
      });

      testWidgets('dragging selects, and the size is remembered', (
        tester,
      ) async {
        await openWith(tester, const []);
        // Sort, then View, then Select, as in the other sections.
        double left(Finder finder) => tester.getTopLeft(finder).dx;
        expect(
          left(find.byTooltip('View')),
          lessThan(left(find.byTooltip('Select images'))),
        );
        await tester.tap(find.byTooltip('View'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Medium pictures'));
        await tester.pumpAndSettle();
        expect(services.store.density, 1);

        final cells = find.byType(PictureCell);
        final finger = await tester.startGesture(tester.getCenter(cells.first));
        await tester.pump(const Duration(milliseconds: 600));
        await finger.moveTo(tester.getCenter(cells.at(2)));
        await finger.up();
        await tester.pumpAndSettle();
        expect(find.text('3 selected'), findsOneWidget);
        await tester.tap(find.widgetWithText(FilledButton, 'Actions'));
        await tester.pumpAndSettle();
        expect(chosen, hasLength(3));
        expect(find.textContaining('selected'), findsNothing);
      });
    });

    testWidgets('a slideshow moves on, comes round and stops at a tap', (
      tester,
    ) async {
      final awake = <bool>[];
      final before = KeepAwake.apply;
      KeepAwake.apply = (on) async => awake.add(on);
      addTearDown(() => KeepAwake.apply = before);
      await open(tester, () => viewer(1));
      await _settle(tester, () => shows('2 of 3'));
      await tester.tap(find.byTooltip('More options'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Slideshow'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('More options'), findsNothing);
      expect(awake, [true]);
      int page() => tester
          .widget<PageView>(find.byType(PageView))
          .controller!
          .page!
          .round();
      for (final expected in [2, 0, 1]) {
        await tester.pump(const Duration(seconds: 4));
        await tester.pumpAndSettle();
        expect(page(), expected);
      }
      await tester.tapAt(const Offset(200, 400));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(find.byTooltip('More options'), findsOneWidget);
      expect(awake, [true, false]);
      await tester.pump(const Duration(seconds: 9));
      expect(page(), 1);
    });

    testWidgets('a copy saved from the viewer is shown next', (tester) async {
      await open(tester, () => viewer(1));
      await _settle(tester, () => shows('2 of 3'));
      await _settle(tester, () => shows('96 × 64'));
      final before = File.fromUri(files[1].reference).readAsBytesSync();
      await tester.tap(find.byTooltip('More options'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save a copy…'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save copy'));
      await _settle(tester, () => shows('3 of 4'));
      expect(find.textContaining('Saved as two (copy).png'), findsOneWidget);
      expect(File('${root.path}/two (copy).png').existsSync(), isTrue);
      expect(File.fromUri(files[1].reference).readAsBytesSync(), before);
    });

    testWidgets('the wallpaper goes where the person says', (tester) async {
      const channel = MethodChannel('test/wallpaper');
      final calls = <Map<Object?, Object?>>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        if (call.method != 'setWallpaper') return null;
        calls.add(call.arguments as Map);
        return true;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      await open(
        tester,
        () => viewer(1),
        platform: ImagePlatform(android: true, channel: channel),
      );
      await _settle(tester, () => shows('2 of 3'));
      await tester.tap(find.byTooltip('More options'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Set as wallpaper'));
      await tester.pumpAndSettle();
      expect(calls, isEmpty);
      await tester.tap(find.text('Lock screen'));
      await tester.pumpAndSettle();
      expect(calls.single['home'], false);
      expect(calls.single['lock'], true);
      expect(calls.single['uri'], files[1].reference.toString());
      expect(find.text('Wallpaper set.'), findsOneWidget);
    });

    testWidgets('the viewer can show where a picture is', (tester) async {
      LibraryFile? located;
      await open(tester, () {
        services.onLocate = (file) => located = file;
        return viewer(1);
      });
      await _settle(tester, () => shows('2 of 3'));
      await tester.tap(find.byTooltip('More options'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Locate in storage'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Locate in storage'));
      await tester.pumpAndSettle();
      expect(located?.reference, files[1].reference);
    });

    testWidgets('looks for new photos when opened, resumed and pulled', (
      tester,
    ) async {
      const channel = MethodChannel('test/images-refresh');
      final messenger = tester.binding.defaultBinaryMessenger;
      var last = DateTime.now().subtract(const Duration(hours: 1));
      var scans = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'deviceIndexStart') {
          scans++;
          last = DateTime.now();
        }
        return call.method == 'deviceIndexStatus'
            ? {'access': 'granted', 'last': last.millisecondsSinceEpoch}
            : null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final device = DeviceLibrary(android: true, channel: channel);
      addTearDown(device.dispose);
      await device.sync();
      await open(
        tester,
        () => ImagesWorkspace(
          library: library,
          device: device,
          onOpen: (_) {},
          onPick: () {},
          onMenu: (_) {},
          onSettings: () {},
          onStorage: null,
        ),
      );
      expect(scans, 1, reason: 'the last scan was an hour ago');

      void resume() {
        tester.binding
          ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
          ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      }

      resume();
      await tester.pumpAndSettle();
      expect(scans, 1, reason: 'the last scan was just now');

      last = DateTime.now().subtract(const Duration(minutes: 5));
      await device.sync();
      resume();
      await tester.pumpAndSettle();
      expect(scans, 2);

      await tester.fling(
        find.byType(CustomScrollView),
        const Offset(0, 400),
        1000,
      );
      await tester.pumpAndSettle();
      expect(scans, 3, reason: 'pulling always looks');

      last = DateTime.now().subtract(const Duration(minutes: 5));
      await device.sync();
      device.paused = true;
      resume();
      await tester.pumpAndSettle();
      expect(scans, 3, reason: 'a paused scan stays paused');
    });

    testWidgets('search fits a phone on its side with the keyboard open', (
      tester,
    ) async {
      final device = DeviceLibrary(android: false);
      addTearDown(device.dispose);
      await open(
        tester,
        () => ImagesWorkspace(
          library: library,
          device: device,
          onOpen: (_) {},
          onPick: () {},
          onMenu: (_) {},
          onSettings: () {},
          onStorage: null,
        ),
        size: const Size(892, 412),
      );
      await tester.tap(find.textContaining('Search images'));
      await tester.pumpAndSettle();
      expect(find.byType(FilterChip), findsWidgets);
      tester.view.viewInsets = const FakeViewPadding(bottom: 230);
      await tester.pumpAndSettle();
      expect(find.byType(FilterChip), findsNothing);
      expect(tester.takeException(), isNull);

      await tester.enterText(find.byType(TextField), 'TWO');
      await tester.pump(const Duration(milliseconds: 300));
      tester.view.viewInsets = FakeViewPadding.zero;
      await tester.pump();
      expect(find.bySemanticsLabel('two.png'), findsOneWidget);
      expect(find.bySemanticsLabel('one.png'), findsNothing);
      await tester.tap(find.bySemanticsLabel('two.png'));
      await tester.pump();
      expect(
        tester
            .state<EditableTextState>(find.byType(EditableText))
            .widget
            .focusNode
            .hasFocus,
        isFalse,
      );
    });
  });
}
