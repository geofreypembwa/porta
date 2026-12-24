import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/files/file_router.dart';
import 'package:porta/features/images/data/image_platform.dart';
import 'package:porta/features/images/edit/image_editor_screen.dart';
import 'package:porta/features/images/edit/image_edits.dart';
import 'package:porta/features/images/edit/save_edited.dart';
import 'package:porta/features/images/image_services.dart';
import 'package:porta/features/images/image_viewer_screen.dart';
import 'package:porta/features/library/local_library.dart';

const _red = Color(0xFFFF0000);
const _green = Color(0xFF00FF00);
const _blue = Color(0xFF0000FF);
const _white = Color(0xFFFFFFFF);

/// 40 by 20: red and green on top, blue and white below.
Future<ui.Image> _quarters() {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  for (final (x, y, color) in [
    (0.0, 0.0, _red),
    (20.0, 0.0, _green),
    (0.0, 10.0, _blue),
    (20.0, 10.0, _white),
  ]) {
    canvas.drawRect(Rect.fromLTWH(x, y, 20, 10), Paint()..color = color);
  }
  return recorder.endRecording().toImage(40, 20);
}

Future<Color> _at(ui.Image image, double x, double y) async {
  final data = (await image.toByteData())!;
  final i =
      ((y * image.height).floor() * image.width + (x * image.width).floor()) *
      4;
  return Color.fromARGB(
    data.getUint8(i + 3),
    data.getUint8(i),
    data.getUint8(i + 1),
    data.getUint8(i + 2),
  );
}

/// The colours of the four quarters: top left, top right, bottom left and
/// bottom right.
Future<List<Color>> _corners(ui.Image image) async => [
  await _at(image, 0.25, 0.25),
  await _at(image, 0.75, 0.25),
  await _at(image, 0.25, 0.75),
  await _at(image, 0.75, 0.75),
];

Matcher _near(Rect rect) => isA<Rect>()
    .having((r) => r.left, 'left', closeTo(rect.left, 1e-9))
    .having((r) => r.top, 'top', closeTo(rect.top, 1e-9))
    .having((r) => r.right, 'right', closeTo(rect.right, 1e-9))
    .having((r) => r.bottom, 'bottom', closeTo(rect.bottom, 1e-9));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('the edited picture', () {
    test('turns and mirrors as seen', () async {
      final picture = await _quarters();
      final right = await renderEdited(
        picture,
        const ImageEdits().turnedRight(),
      );
      expect((right.width, right.height), (20, 40));
      expect(await _corners(right), [_blue, _red, _white, _green]);

      final mirrored = await renderEdited(
        picture,
        const ImageEdits().mirrored(),
      );
      expect(await _corners(mirrored), [_green, _red, _white, _blue]);

      // Turning a mirrored picture still turns it to the right.
      final both = await renderEdited(
        picture,
        const ImageEdits().mirrored().turnedRight(),
      );
      expect(await _corners(both), [_white, _green, _blue, _red]);
    });

    test('keeps the crop on the same part when turned or mirrored', () async {
      final picture = await _quarters();
      const green = ImageEdits(crop: Rect.fromLTRB(0.5, 0, 1, 0.5));
      for (final edits in [
        green,
        green.turnedRight(),
        green.mirrored(),
        green.turnedRight().turnedRight().mirrored().turnedRight(),
      ]) {
        final image = await renderEdited(picture, edits);
        expect(image.width * image.height, 200);
        expect(await _corners(image), everyElement(_green));
      }
    });

    test('has no empty corners when straightened', () async {
      final picture = await _quarters();
      for (final angle in [-ImageEdits.maxAngle, -0.2, 0.1, 0.5]) {
        final image = await renderEdited(picture, ImageEdits(angle: angle));
        final data = (await image.toByteData())!;
        for (var i = 3; i < data.lengthInBytes; i += 4) {
          expect(data.getUint8(i), greaterThan(250), reason: '$angle at $i');
        }
      }
    });

    test('changes colours the way each slider says', () async {
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawColor(const Color(0xFF906040), BlendMode.src);
      final picture = await recorder.endRecording().toImage(4, 4);
      Future<Color> look(ImageEdits edits) async =>
          _at(await renderEdited(picture, edits), 0.5, 0.5);
      double spread(Color c) =>
          math.max(c.r, math.max(c.g, c.b)) - math.min(c.r, math.min(c.g, c.b));

      final plain = await look(const ImageEdits());
      expect(plain, const Color(0xFF906040));
      expect(
        (await look(const ImageEdits(brightness: 0.5))).r,
        greaterThan(plain.r),
      );
      expect(
        (await look(const ImageEdits(brightness: -0.5))).r,
        lessThan(plain.r),
      );
      expect(
        (await look(const ImageEdits(contrast: 0.5))).b,
        lessThan(plain.b),
      );
      expect(
        (await look(const ImageEdits(contrast: 0.5))).r,
        greaterThan(plain.r),
      );
      expect(
        spread(await look(const ImageEdits(saturation: 0.5))),
        greaterThan(spread(plain)),
      );
      expect(
        spread(await look(const ImageEdits(saturation: -1))),
        lessThan(0.01),
      );
      final warm = await look(const ImageEdits(warmth: 1));
      expect(warm.r, greaterThan(plain.r));
      expect(warm.b, lessThan(plain.b));
      expect(
        spread(await look(const ImageEdits(filter: PhotoFilter.mono))),
        lessThan(0.01),
      );
    });

    test(
      'draws where the line was put, turned along with the picture',
      () async {
        final picture = await _quarters();
        const edits = ImageEdits(
          strokes: [
            EditStroke(
              points: [Offset(5, 5)],
              color: Color(0xFF000000),
              width: 6,
            ),
          ],
        );
        expect(
          await _at(await renderEdited(picture, edits), 0.125, 0.25),
          const Color(0xFF000000),
        );
        expect(
          await _at(
            await renderEdited(picture, edits.turnedRight()),
            0.75,
            0.125,
          ),
          const Color(0xFF000000),
        );
      },
    );
  });

  group('crop', () {
    test('a corner, a side and the middle move what they should', () {
      const crop = Rect.fromLTRB(0.2, 0.2, 0.8, 0.8);
      expect(
        dragCrop(crop, (x: -1, y: -1), const Offset(0.1, -0.5)),
        _near(const Rect.fromLTRB(0.3, 0, 0.8, 0.8)),
      );
      expect(
        dragCrop(crop, (x: 1, y: 0), const Offset(0.1, 0.5)),
        _near(const Rect.fromLTRB(0.2, 0.2, 0.9, 0.8)),
      );
      expect(
        dragCrop(crop, (x: 0, y: 0), const Offset(0.5, 0.1)),
        _near(const Rect.fromLTRB(0.4, 0.3, 1, 0.9)),
      );
      final tiny = dragCrop(crop, (x: 1, y: 1), const Offset(-5, -5));
      expect(tiny.width, greaterThan(0.05));
      expect(tiny.height, greaterThan(0.05));
    });

    test('a chosen shape is kept and stays inside the picture', () {
      final start = cropOfShape(ImageEdits.whole, 0.5);
      expect(start, _near(const Rect.fromLTRB(0.25, 0, 0.75, 1)));
      final random = math.Random(1);
      // 0.02 is an upright shape on a long panorama.
      for (final ratio in [0.5, 0.02, 3.0]) {
        var crop = cropOfShape(ImageEdits.whole, ratio);
        for (var i = 0; i < 500; i++) {
          crop = dragCrop(
            crop,
            (x: random.nextInt(3) - 1, y: random.nextInt(3) - 1),
            Offset(random.nextDouble() - 0.5, random.nextDouble() - 0.5),
            ratio: ratio,
          );
          expect(crop.width / crop.height, closeTo(ratio, 1e-6));
          expect(crop.left, greaterThanOrEqualTo(-1e-9));
          expect(crop.top, greaterThanOrEqualTo(-1e-9));
          expect(crop.right, lessThanOrEqualTo(1 + 1e-9));
          expect(crop.bottom, lessThanOrEqualTo(1 + 1e-9));
          expect(crop.longestSide, greaterThan(0.05));
          // Never too thin to hold, unless it had to start that way.
          if (ratio != 0.02) expect(crop.shortestSide, greaterThan(0.059));
        }
      }
    });

    test('a finger holds the nearest part', () {
      const crop = Rect.fromLTRB(100, 100, 300, 300);
      expect(gripAt(const Offset(95, 105), crop), (x: -1, y: -1));
      expect(gripAt(const Offset(200, 310), crop), (x: 0, y: 1));
      expect(gripAt(const Offset(200, 200), crop), (x: 0, y: 0));
      expect(gripAt(const Offset(20, 200), crop), isNull);
    });
  });

  group('saving', () {
    late Directory folder;
    setUp(() => folder = Directory.systemTemp.createTempSync('porta-edit-'));
    tearDown(() => folder.deleteSync(recursive: true));

    LibraryFile put(String name) {
      final file = File('${folder.path}/$name')
        ..writeAsBytesSync(
          File('test/fixtures/images/sample.png').readAsBytesSync(),
        );
      return LibraryFile(file.uri, FileDetails(name: name));
    }

    test('names the copy once', () {
      expect(editedName('IMG_1.heic', 'jpg'), 'IMG_1 edited.jpg');
      expect(editedName('IMG_1 edited.jpg', 'jpg'), 'IMG_1 edited.jpg');
      expect(
        editedName('IMG_1 edited (copy 2).jpg', 'jpg'),
        'IMG_1 edited.jpg',
      );
      expect(editedName('noext', 'png'), 'noext edited.png');
    });

    test('writes a new file each time and leaves the original', () async {
      final file = put('a.png');
      final before = File.fromUri(file.reference).readAsBytesSync();
      Future<Uri> save() async => saveEdited(
        file: file,
        format: ImageFormat.png,
        picture: await _quarters(),
        edits: const ImageEdits().turnedRight(),
        platform: ImagePlatform(android: false),
      );
      final first = await save();
      final second = await save();
      expect(first.pathSegments.last, 'a edited.png');
      expect(second.pathSegments.last, 'a edited (copy).png');
      expect(File.fromUri(file.reference).readAsBytesSync(), before);
      expect(folder.listSync(), hasLength(3));
      final codec = await ui.instantiateImageCodec(
        File.fromUri(first).readAsBytesSync(),
      );
      final image = (await codec.getNextFrame()).image;
      expect((image.width, image.height), (20, 40));
      expect(await _corners(image), [_blue, _red, _white, _green]);
    });

    test('photos on Android are written as JPEG by the system', () async {
      const channel = MethodChannel('porta/images');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      MethodCall? call;
      messenger.setMockMethodCallHandler(channel, (c) async {
        call = c;
        return Uint8List.fromList([1, 2, 3]);
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final file = put('b.heic');
      final saved = await saveEdited(
        file: file,
        format: ImageFormat.heic,
        picture: await _quarters(),
        edits: const ImageEdits(brightness: 0.2),
        platform: ImagePlatform(android: true),
      );
      expect(call!.method, 'encodeJpeg');
      final sent = call!.arguments as Map;
      expect((sent['width'], sent['height']), (40, 20));
      expect((sent['pixels'] as Uint8List), hasLength(40 * 20 * 4));
      expect(sent['uri'], file.reference.toString());
      expect(saved.pathSegments.last, 'b edited.jpg');
      expect(File.fromUri(saved).readAsBytesSync(), [1, 2, 3]);
    });

    test('a file that cannot be written says why', () async {
      final file = put('c.png');
      final gone = LibraryFile(
        Uri.file('${folder.path}/nowhere/c.png'),
        file.details,
      );
      await expectLater(
        saveEdited(
          file: gone,
          format: ImageFormat.png,
          picture: await _quarters(),
          edits: const ImageEdits(contrast: 1),
          platform: ImagePlatform(android: false),
        ),
        throwsA(isA<EditSaveFailure>()),
      );
    });

    testWidgets('the viewer opens the editor and shows the saved copy', (
      tester,
    ) async {
      final file = put('photo.png');
      final images = ImageServices.inMemory();
      await tester.pumpWidget(
        ImageScope(
          services: images,
          child: MaterialApp(
            home: ImageViewerScreen.browse(gallery: ImageGallery([file], 0)),
          ),
        ),
      );
      Future<void> until(bool Function() done) async {
        for (var i = 0; i < 100 && !done(); i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(done(), isTrue);
      }

      bool ready(Finder button) =>
          button.evaluate().isNotEmpty &&
          tester.widget<IconButton>(button).onPressed != null;
      final edit = find.widgetWithIcon(IconButton, Icons.edit_outlined);
      await until(() => ready(edit));
      await tester.tap(edit);
      await until(
        () => find.byTooltip('Rotate').hitTestable().evaluate().isNotEmpty,
      );
      await until(
        () => find.byType(CircularProgressIndicator).evaluate().isEmpty,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Rotate'));
      await tester.pump();
      await tester.tap(find.text('Save copy'));
      await until(() => find.byType(ImageEditorScreen).evaluate().isEmpty);
      await until(() => find.text('photo edited.png').evaluate().isNotEmpty);
      expect(find.textContaining('The original is unchanged'), findsOneWidget);
      expect(File('${folder.path}/photo edited.png').existsSync(), isTrue);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  group('the editor', () {
    ImageEdits? saved;
    EditSaveFailure? problem;

    Future<void> open(
      WidgetTester tester, {
      Size size = const Size(412, 892),
    }) async {
      saved = null;
      problem = null;
      tester.view
        ..physicalSize = size
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final bytes = File('test/fixtures/images/sample.png').readAsBytesSync();
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.of(context).push<Uri>(
                MaterialPageRoute(
                  builder: (_) => ImageEditorScreen(
                    file: LibraryFile(
                      Uri.file('/s/a.png'),
                      const FileDetails(name: 'a.png'),
                    ),
                    format: ImageFormat.png,
                    image: MemoryImage(bytes),
                    platform: ImagePlatform(android: false),
                    save:
                        ({
                          required file,
                          required format,
                          required picture,
                          required edits,
                          required platform,
                        }) async {
                          if (problem case final problem?) throw problem;
                          saved = edits;
                          return Uri.file('/s/a edited.png');
                        },
                  ),
                ),
              ),
              child: const Text('go'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('go'));
      for (var i = 0; i < 50; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        if (i > 10 &&
            find.byType(CircularProgressIndicator).evaluate().isEmpty) {
          break;
        }
      }
      expect(find.byType(CircularProgressIndicator), findsNothing);
    }

    bool enabled(WidgetTester tester, String tooltip) =>
        tester
            .widget<IconButton>(
              find
                  .ancestor(
                    of: find.byTooltip(tooltip),
                    matching: find.byType(IconButton),
                  )
                  .first,
            )
            .onPressed !=
        null;
    Finder saveButton() => find.widgetWithText(FilledButton, 'Save copy');

    testWidgets('undo and redo step through changes', (tester) async {
      await open(tester);
      expect(tester.widget<FilledButton>(saveButton()).onPressed, isNull);
      expect(enabled(tester, 'Undo'), isFalse);
      await tester.tap(find.byTooltip('Rotate'));
      await tester.pump();
      await tester.tap(find.byTooltip('Flip'));
      await tester.pump();
      await tester.tap(find.byTooltip('Undo'));
      await tester.pump();
      expect(enabled(tester, 'Redo'), isTrue);
      await tester.tap(saveButton());
      await tester.pumpAndSettle();
      expect((saved!.turns, saved!.flipped), (1, false));
      expect(find.byType(ImageEditorScreen), findsNothing);
    });

    testWidgets('crops, adjusts, filters and draws', (tester) async {
      await open(tester);
      await tester.ensureVisible(find.text('1:1'));
      await tester.pump();
      await tester.tap(find.text('1:1'));
      await tester.pump();
      await tester.tap(find.text('Adjust'));
      await tester.pump();
      await tester.tap(find.text('Contrast'));
      await tester.pump();
      await tester.drag(find.byType(Slider), const Offset(60, 0));
      await tester.pump();
      await tester.tap(find.text('Filters'));
      await tester.pump();
      await tester.tap(find.text('Warm'));
      await tester.pump();
      await tester.tap(find.text('Draw'));
      await tester.pump();
      await tester.ensureVisible(find.byTooltip('Blue'));
      await tester.pump();
      await tester.tap(find.byTooltip('Blue'));
      await tester.pump();
      final middle = tester.getCenter(
        find.bySemanticsLabel('Preview of a.png'),
      );
      await tester.dragFrom(middle, const Offset(80, 0));
      await tester.pump();
      await tester.tap(saveButton());
      await tester.pumpAndSettle();
      final edits = saved!;
      // The sample is 96 by 64.
      expect(edits.crop.width * 96, closeTo(edits.crop.height * 64, 1e-6));
      expect(edits.contrast, greaterThan(0));
      expect(edits.brightness, 0);
      expect(edits.filter, PhotoFilter.warm);
      final stroke = edits.strokes.single;
      expect(stroke.color, const Color(0xFF1E88E5));
      expect(stroke.points.first.dx, closeTo(48, 6));
      expect(stroke.points.first.dy, closeTo(32, 1));
      expect(stroke.points.last.dx, greaterThan(stroke.points.first.dx + 5));
    });

    testWidgets('a line lands under the finger on a turned picture', (
      tester,
    ) async {
      await open(tester);
      await tester.tap(find.byTooltip('Rotate'));
      await tester.pump();
      await tester.tap(find.text('Draw'));
      await tester.pump();
      final middle = tester.getCenter(
        find.bySemanticsLabel('Preview of a.png'),
      );
      await tester.dragFrom(middle, const Offset(80, 0));
      await tester.pump();
      await tester.tap(saveButton());
      await tester.pumpAndSettle();
      // Turned to the right, the picture's top is on the right of the screen.
      final points = saved!.strokes.single.points;
      expect(points.first.dx, closeTo(48, 1));
      expect(points.last.dx, closeTo(48, 1));
      expect(points.last.dy, lessThan(points.first.dy - 5));
    });

    testWidgets('dragging the frame crops, in one undo step', (tester) async {
      await open(tester);
      final preview = tester.getRect(find.bySemanticsLabel('Preview of a.png'));
      final height = preview.width * 64 / 96;
      final corner = Offset(preview.left, preview.center.dy - height / 2);
      await tester.dragFrom(corner + const Offset(4, 4), const Offset(120, 60));
      await tester.pump();
      expect(enabled(tester, 'Undo'), isTrue);
      await tester.tap(find.byTooltip('Undo'));
      await tester.pump();
      expect(enabled(tester, 'Undo'), isFalse);
      expect(tester.widget<FilledButton>(saveButton()).onPressed, isNull);
      await tester.tap(find.byTooltip('Redo'));
      await tester.pump();
      await tester.tap(saveButton());
      await tester.pumpAndSettle();
      expect(saved!.crop.left, greaterThan(0.1));
      expect(saved!.crop.top, greaterThan(0.05));
      expect(saved!.crop.right, 1);
      expect(saved!.crop.bottom, 1);
    });

    testWidgets('leaving with changes asks first', (tester) async {
      await open(tester);
      await tester.tap(find.byTooltip('Flip'));
      await tester.pump();
      await tester.tap(find.byType(CloseButton));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Keep editing'));
      await tester.pumpAndSettle();
      expect(find.byType(ImageEditorScreen), findsOneWidget);
      await tester.tap(find.byType(CloseButton));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Discard'));
      await tester.pumpAndSettle();
      expect(find.byType(ImageEditorScreen), findsNothing);
      expect(saved, isNull);
    });

    testWidgets('a failed save keeps the work', (tester) async {
      await open(tester);
      problem = const EditSaveFailure('No room.');
      await tester.tap(find.byTooltip('Flip'));
      await tester.pump();
      await tester.tap(saveButton());
      await tester.pumpAndSettle();
      expect(find.text('No room.'), findsOneWidget);
      problem = null;
      await tester.tap(saveButton());
      await tester.pumpAndSettle();
      expect(saved!.flipped, isTrue);
    });

    for (final size in const [
      Size(320, 568),
      Size(740, 360),
      Size(1280, 800),
    ]) {
      testWidgets('every tool fits ${size.width}x${size.height}', (
        tester,
      ) async {
        await open(tester, size: size);
        for (final tool in ['Adjust', 'Filters', 'Draw', 'Crop']) {
          await tester.tap(find.text(tool));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: tool);
        }
        expect(saveButton().hitTestable(), findsOneWidget);
      });
    }
  });
}
