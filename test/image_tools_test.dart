import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/features/bin/bin.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/images/data/image_platform.dart';
import 'package:porta/features/images/domain/image_item.dart';
import 'package:porta/features/images/image_services.dart';
import 'package:porta/features/images/tools/clean_up.dart';
import 'package:porta/features/images/tools/clean_up_screen.dart';
import 'package:porta/features/images/tools/save_copy.dart';
import 'package:porta/features/library/local_library.dart';

Future<ui.Image> _picture(int width, int height) async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawRect(
    Rect.fromLTWH(0, 0, width / 2, height.toDouble()),
    Paint()..color = const Color(0xFF0000FF),
  );
  final drawing = recorder.endRecording();
  final image = await drawing.toImage(width, height);
  drawing.dispose();
  return image;
}

void main() {
  late Directory root;
  setUp(() => root = Directory.systemTemp.createTempSync('porta-tools'));
  tearDown(() => root.deleteSync(recursive: true));

  ImageItem put(String path, List<int> bytes, {DateTime? modified}) {
    final file = File('${root.path}/$path')
      ..parent.createSync(recursive: true)
      ..writeAsBytesSync(bytes);
    return ImageItem(
      reference: file.uri,
      details: FileDetails(
        name: path.split('/').last,
        byteLength: bytes.length,
      ),
      folder: file.parent.path,
      modified: modified,
    );
  }

  List<int> data(int size, {int last = 1}) => [
    ...List.filled(size - 1, 7),
    last,
  ];

  group('same pictures', () {
    test('needs the same bytes, not only the same size', () async {
      final sets = await findSameImages([
        put('a.png', data(100000)),
        put('b.png', data(100000)),
        put('c.png', data(100000, last: 2)),
        put('d.png', data(5)),
      ]);
      expect(
        [
          for (final set in sets) {for (final item in set) item.name},
        ],
        [
          {'a.png', 'b.png'},
        ],
      );
    });

    test('one file under two names is not two copies', () async {
      final first = put('a.png', data(50));
      Link('${root.path}/again.png').createSync('${root.path}/a.png');
      final again = ImageItem(
        reference: File('${root.path}/again.png').uri,
        details: const FileDetails(name: 'again.png', byteLength: 50),
      );
      expect(await findSameImages([first, again]), isEmpty);
      // With a real copy as well, the two names still count once.
      final sets = await findSameImages([first, put('b.png', data(50)), again]);
      expect(sets.single.map((item) => item.name), ['a.png', 'b.png']);
    });

    test('keeps the camera copy, then the oldest, and puts the biggest waste '
        'first', () async {
      final sets = await findSameImages([
        put('x/old.png', data(20), modified: DateTime(2020)),
        put('DCIM/new.png', data(20), modified: DateTime(2026)),
        put('y/late.png', data(900), modified: DateTime(2026)),
        put('y/early.png', data(900), modified: DateTime(2021)),
      ]);
      expect(
        [for (final set in sets) set.first.name],
        ['early.png', 'new.png'],
      );
    });

    test('the largest come first', () {
      final items = [put('a', data(3)), put('b', data(9)), put('c', data(5))];
      expect(largestImages(items, limit: 2).map((item) => item.name), [
        'b',
        'c',
      ]);
    });
  });

  group('clean up screen', () {
    late Bin bin;
    late List<ImageItem> items;

    Future<void> settle(WidgetTester tester, bool Function() done) async {
      for (var i = 0; i < 100 && !done(); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(done(), isTrue, reason: 'timed out');
    }

    Future<void> show(
      WidgetTester tester, {
      List<ImageItem> more = const [],
    }) async {
      tester.view.physicalSize = const Size(412, 892);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      bin = Bin();
      items = [
        put('one.png', data(2000), modified: DateTime(2020)),
        put('two.png', data(2000), modified: DateTime(2021)),
        ...more,
      ];
      await tester.pumpWidget(
        ImageScope(
          services: ImageServices.inMemory(bin: bin),
          child: MaterialApp(
            home: CleanUpScreen(
              items: items,
              library: LocalLibrary(),
              onOpen: (_) {},
            ),
          ),
        ),
      );
      await settle(tester, () => find.text('two.png').evaluate().isNotEmpty);
    }

    bool there(int i) => File.fromUri(items[i].reference).existsSync();

    testWidgets('bins the extra copy and keeps one', (tester) async {
      await show(tester);
      await tester.tap(find.text('Select the extra copies'));
      await tester.pump();
      expect(find.text('Delete 1 (2.0 KB)…'), findsOneWidget);
      await tester.tap(find.text('Delete 1 (2.0 KB)…'));
      await settle(
        tester,
        () => find.text('Move to bin').evaluate().isNotEmpty,
      );
      await tester.tap(find.text('Move to bin'));
      await settle(
        tester,
        () => find.text('No identical copies found.').evaluate().isNotEmpty,
      );
      expect(there(0), isTrue);
      expect(there(1), isFalse);
      expect(bin.items.single.name, 'two.png');
    });

    testWidgets('pressing Delete twice asks once', (tester) async {
      await show(tester);
      await tester.tap(find.text('Select the extra copies'));
      await tester.pump();
      await tester.tap(find.text('Delete 1 (2.0 KB)…'));
      await tester.tap(find.text('Delete 1 (2.0 KB)…'));
      await settle(
        tester,
        () => find.byType(AlertDialog).evaluate().isNotEmpty,
      );
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await tester.pump(const Duration(milliseconds: 300));
      }
      expect(find.byType(AlertDialog), findsOneWidget);
    });

    testWidgets('lists only what it could delete', (tester) async {
      await show(
        tester,
        more: [
          ImageItem(
            reference: Uri.parse('content://picked/1'),
            details: const FileDetails(name: 'picked.png', byteLength: 9000),
          ),
        ],
      );
      await tester.tap(find.text('Largest'));
      await tester.pumpAndSettle();
      expect(find.text('one.png'), findsOneWidget);
      expect(find.text('picked.png'), findsNothing);
    });

    testWidgets('will not delete every copy', (tester) async {
      await show(tester);
      await tester.tap(find.text('one.png'));
      await tester.tap(find.text('two.png'));
      await tester.pump();
      await tester.tap(find.textContaining('Delete 2'));
      await tester.pump();
      expect(find.text('Keep at least one copy of each picture.'), findsOne);
      expect(find.byType(AlertDialog), findsNothing);
      expect(there(0) && there(1), isTrue);
    });

    testWidgets('a copy that changed since it was compared is left alone', (
      tester,
    ) async {
      await show(tester);
      File.fromUri(items[1].reference).writeAsBytesSync(data(2000, last: 9));
      await tester.tap(find.text('two.png'));
      await tester.pump();
      await tester.tap(find.textContaining('Delete 1'));
      await settle(
        tester,
        () => find.textContaining('is not the same').evaluate().isNotEmpty,
      );
      expect(find.byType(AlertDialog), findsNothing);
      expect(there(1), isTrue);
    });
  });

  group('save a copy', () {
    LibraryFile original() {
      final file = File('${root.path}/photo.heic')..writeAsBytesSync([1, 2, 3]);
      return LibraryFile(file.uri, const FileDetails(name: 'photo.heic'));
    }

    test('writes a smaller PNG beside the original, which stays', () async {
      final file = original();
      final saved = await saveCopy(
        file: file,
        picture: await _picture(400, 200),
        choice: (edge: 100, jpeg: false),
        platform: ImagePlatform(android: false),
      );
      expect(saved.pathSegments.last, 'photo 100px.png');
      final codec = await ui.instantiateImageCodec(
        File.fromUri(saved).readAsBytesSync(),
      );
      final image = (await codec.getNextFrame()).image;
      expect((image.width, image.height), (100, 50));
      expect(File.fromUri(file.reference).readAsBytesSync(), [1, 2, 3]);
    });

    test('a JPEG is written by the system, on white, at full size', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      const channel = MethodChannel('test/copy');
      Uint8List? pixels;
      int? width;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            pixels = (call.arguments as Map)['pixels'] as Uint8List;
            width = (call.arguments as Map)['width'] as int;
            return Uint8List.fromList([9, 9]);
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );
      final saved = await saveCopy(
        file: original(),
        picture: await _picture(40, 20),
        choice: (edge: null, jpeg: true),
        platform: ImagePlatform(android: true, channel: channel),
      );
      expect(saved.pathSegments.last, 'photo.jpg');
      expect(width, 40);
      // The right half was clear.
      expect(pixels!.sublist(30 * 4, 30 * 4 + 4), [255, 255, 255, 255]);
    });

    testWidgets('offers only smaller sizes, and no JPEG off Android', (
      tester,
    ) async {
      CopyChoice? choice;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async => choice = await chooseCopy(
                context,
                width: 1500,
                height: 900,
                canWriteJpeg: false,
              ),
              child: const Text('go'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      expect(find.text('2048 px'), findsNothing);
      expect(find.text('JPEG'), findsNothing);
      await tester.tap(find.text('1280 px'));
      await tester.tap(find.text('Save copy'));
      await tester.pumpAndSettle();
      expect(choice, (edge: 1280, jpeg: false));
    });
  });
}
