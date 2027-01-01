import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/app/porta_app.dart';
import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/files/file_router.dart';
import 'package:porta/features/images/viewer_image.dart';
import 'package:porta/features/settings/supported_formats_screen.dart';

import 'support/test_file_access.dart';

const _fixtures = 'test/fixtures/images';

Future<void> _waitFor(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 60; i++) {
    await tester.pump(const Duration(milliseconds: 30));
    if (finder.evaluate().isNotEmpty) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
  }
  expect(finder, findsOneWidget);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const samples = {
    'sample.jpg': ImageFormat.jpeg,
    'sample.png': ImageFormat.png,
    'sample.gif': ImageFormat.gif,
    'sample.webp': ImageFormat.webp,
    'sample.bmp': ImageFormat.bmp,
  };
  for (final sample in samples.entries) {
    test('loads and decodes real ${sample.value.label} pixels', () async {
      final file = File('$_fixtures/${sample.key}');
      final selection = SelectedFile(
        details: FileDetails(name: sample.key),
        access: LocalFileAccess(file.path),
      );
      final image = await loadViewerImage(selection, sample.value);
      expect((image.width, image.height), (96, 64));
      final codec = await ui.instantiateImageCodec(await file.readAsBytes());
      try {
        expect(codec.frameCount, sample.value == ImageFormat.gif ? 2 : 1);
        for (var frame = 0; frame < codec.frameCount; frame++) {
          final decoded = (await codec.getNextFrame()).image;
          try {
            expect((decoded.width, decoded.height), (96, 64));
            expect(await decoded.toByteData(), isNotNull);
          } finally {
            decoded.dispose();
          }
        }
      } finally {
        codec.dispose();
      }
    });
  }

  // The test machine has no AVIF decoder, as Linux and old phones have none.
  test('an AVIF picture is known, and says why it cannot be shown', () async {
    const selection = SelectedFile(
      details: FileDetails(name: 'sample.avif'),
      access: LocalFileAccess('$_fixtures/sample.avif'),
    );
    expect(
      detectImageFormat(File('$_fixtures/sample.avif').readAsBytesSync()),
      ImageFormat.avif,
    );
    await expectLater(
      loadViewerImage(selection, ImageFormat.avif),
      throwsA(ImageOpenProblem.unsupportedAvif),
    );
  }, skip: systemPicturesSupported);

  testWidgets('the formats screen claims HEIC and AVIF only where they open', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: SupportedFormatsScreen()));
    String text(Pattern pattern) =>
        tester.widget<Text>(find.textContaining(pattern).first).data!;
    expect(text('JPEG'), isNot(contains('AVIF')));
    expect(text('JPEG'), isNot(contains('HEIC')));
    expect(text(RegExp('Listed but not opened')), contains('AVIF'));
  }, skip: systemPicturesSupported);

  test(
    'rejects oversized intrinsic dimensions before decoding a frame',
    () async {
      const selection = SelectedFile(
        details: FileDetails(name: 'oversize.png'),
        access: LocalFileAccess('$_fixtures/oversize.png'),
      );
      await expectLater(
        loadViewerImage(selection, ImageFormat.png),
        throwsA(ImageOpenProblem.tooLarge),
      );
    },
  );

  testWidgets('opens an image, zooms, pans, fits, and returns to Home', (
    tester,
  ) async {
    final bytes = File('$_fixtures/sample.png').readAsBytesSync();
    await tester.pumpWidget(
      PortaApp(
        pickFile: () async =>
            memorySelection('map.dat', bytes, byteLength: bytes.length),
      ),
    );
    await tester.tap(find.text('Open a file'));
    final canvas = find.byType(InteractiveViewer);
    await _waitFor(
      tester,
      find.descendant(
        of: canvas,
        matching: find.byWidgetPredicate(
          (widget) => widget is RawImage && widget.image != null,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('map.dat'), findsOneWidget);
    expect(find.textContaining('PNG  ·  96 × 64'), findsOneWidget);
    final controller = tester
        .widget<InteractiveViewer>(canvas)
        .transformationController!;
    final fit = find.widgetWithText(TextButton, '100%');

    await tester.tap(find.byTooltip('Zoom in'));
    await tester.pump();
    expect(controller.value.getMaxScaleOnAxis(), closeTo(1.5, 0.001));
    final offset = controller.value.getTranslation().x;
    await tester.drag(canvas, const Offset(35, 0));
    await tester.pumpAndSettle();
    expect(controller.value.getTranslation().x, isNot(offset));

    await tester.tap(find.widgetWithText(TextButton, '150%'));
    await tester.pump();
    expect(controller.value.getMaxScaleOnAxis(), 1);
    expect(controller.value.getTranslation().x, 0);
    expect(fit, findsOneWidget);

    await tester.tap(find.byTooltip('Rotate clockwise'));
    await tester.pump();
    expect(
      tester
          .widget<RotatedBox>(
            find.descendant(of: canvas, matching: find.byType(RotatedBox)),
          )
          .quarterTurns,
      1,
    );

    // One tap hides the bars, another brings them back.
    final center = tester.getCenter(canvas);
    await tester.tapAt(center);
    // A tap counts once it can no longer become a double tap.
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.text('map.dat'), findsNothing);
    await tester.tapAt(center);
    // A tap counts once it can no longer become a double tap.
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.text('map.dat'), findsOneWidget);

    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tapAt(center);
    await tester.pumpAndSettle();
    expect(controller.value.getMaxScaleOnAxis(), closeTo(2, 0.001));

    await tester.tap(find.widgetWithText(TextButton, '200%'));
    await tester.pump();
    final left = await tester.startGesture(
      center - const Offset(42, 0),
      pointer: 1,
    );
    final right = await tester.startGesture(
      center + const Offset(42, 0),
      pointer: 2,
    );
    // The second finger takes the drag away from the pages.
    await tester.pump();
    for (var step = 0; step < 6; step++) {
      await left.moveBy(const Offset(-10, 0));
      await right.moveBy(const Offset(10, 0));
      await tester.pump();
    }
    await left.up();
    await right.up();
    await tester.pumpAndSettle();
    expect(controller.value.getMaxScaleOnAxis(), greaterThan(1));

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(InteractiveViewer), findsNothing);
    expect(find.text('map.dat'), findsNothing);
    expect(find.text('Open a file'), findsOneWidget);
  });

  testWidgets('a valid signature with corrupt content shows a viewer error', (
    tester,
  ) async {
    final good = File('$_fixtures/sample.png').readAsBytesSync();
    await tester.pumpWidget(
      PortaApp(
        pickFile: () async =>
            memorySelection('corrupt.png', good.take(12).toList()),
      ),
    );
    await tester.tap(find.text('Open a file'));
    final error = find.text(ImageOpenProblem.corrupt.message);
    await _waitFor(tester, error);
    expect(error, findsOneWidget);
    expect(find.byType(InteractiveViewer), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('corrupt.png'), findsNothing);
    expect(find.text('Open a file'), findsOneWidget);
  });

  testWidgets('empty detected content remains on the home screen', (
    tester,
  ) async {
    await tester.pumpWidget(
      PortaApp(pickFile: () async => memorySelection('empty.png', [])),
    );
    await tester.tap(find.text('Open a file'));
    await tester.pumpAndSettle();
    expect(find.text('This file is empty.'), findsOneWidget);
  });
}
