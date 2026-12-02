import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:porta/features/documents/document_content.dart';
import 'package:porta/features/documents/text_document_view.dart';
import 'package:porta/features/documents/text_format.dart';
import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/files/file_router.dart';
import 'package:porta/features/images/viewer_image.dart';

const _rounds = 5;
const _fixtureRoot = String.fromEnvironment('PORTA_PERFORMANCE_FIXTURES');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  if (_fixtureRoot.isEmpty) {
    throw StateError(
      'Set PORTA_PERFORMANCE_FIXTURES to the generated fixture directory.',
    );
  }

  testWidgets(
    'time viewer loading and text scrolling in the debug test harness',
    (tester) async {
      // The Flutter tester uses software rendering and synthetic frames. These
      // measurements are operations on the host, independent of a native window.
      Pdfrx.cacheDirectoryPath = Directory.systemTemp.path;
      for (final size in ['small', 'medium', 'large']) {
        final image = _fixture('$size.png');
        final text = _fixture('$size.txt');
        final pdf = _fixture('$size.pdf');
        final expectedImage = {
          'small': 96,
          'medium': 1024,
          'large': 2048,
        }[size];
        await tester.runAsync(() async {
          await _sample(
            '$size PNG inspect and first decoded frame',
            image,
            () async {
              final decoded = await loadViewerImage(image, ImageFormat.png);
              expect(decoded.width, expectedImage);
              final first = Completer<void>();
              final stream = decoded.provider.resolve(ImageConfiguration.empty);
              final listener = ImageStreamListener(
                (info, _) {
                  info.dispose();
                  if (!first.isCompleted) first.complete();
                },
                onError: (error, trace) {
                  if (!first.isCompleted) first.completeError(error, trace);
                },
              );
              stream.addListener(listener);
              try {
                await first.future.timeout(const Duration(seconds: 15));
              } finally {
                stream.removeListener(listener);
                await decoded.provider.evict();
              }
            },
          );
          await _sample('$size TXT load and parse', text, () async {
            final content = await DocumentContent.load(text, TextFormat.plain);
            expect(content.text.length, text.details.byteLength);
          });
          await _sample(
            '$size PDF open and rasterize first page',
            pdf,
            () async {
              final lease = await pdf.openDocumentPath();
              final document = await PdfDocument.openFile(lease.path);
              try {
                final raster = await document.pages.first.render(
                  width: 306,
                  height: 396,
                );
                expect(raster, isNotNull);
                raster?.dispose();
              } finally {
                await document.dispose();
              }
            },
          );
          await _compareReads(image);
        });
        final content = await tester.runAsync(
          () => DocumentContent.load(text, TextFormat.plain),
        );
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: TextDocumentView(
                content: content!,
                textSize: 16,
                wrap: true,
                showSearch: false,
                monospace: false,
              ),
            ),
          ),
        );
        final scroll = find.byType(SingleChildScrollView).first;
        final times = <int>[];
        for (var i = 0; i < _rounds; i++) {
          final watch = Stopwatch()..start();
          await tester.drag(scroll, const Offset(0, -180));
          await tester.pump();
          times.add(watch.elapsedMicroseconds);
        }
        _print('$size TXT scroll gesture and pump', text, times);
        await tester.pumpWidget(const SizedBox.shrink());
      }
    },
  );
}

SelectedFile _fixture(String name) {
  final file = File('$_fixtureRoot/$name');
  return SelectedFile(
    details: FileDetails(name: name, byteLength: file.lengthSync()),
    access: LocalFileAccess(file.path),
  );
}

Future<void> _sample(
  String name,
  SelectedFile fixture,
  Future<void> Function() operation,
) async {
  final times = <int>[];
  for (var i = 0; i < _rounds; i++) {
    final watch = Stopwatch()..start();
    await operation();
    times.add(watch.elapsedMicroseconds);
  }
  _print(name, fixture, times);
}

Future<void> _compareReads(SelectedFile fixture) async {
  final file = File('$_fixtureRoot/${fixture.details.name}');
  final exactSize = fixture.details.byteLength!;
  final legacy = <int>[];
  final current = <int>[];
  Future<void> measure(bool useLegacy) async {
    final watch = Stopwatch()..start();
    final Uint8List bytes;
    if (useLegacy) {
      if (await file.length() > exactSize) throw StateError('Fixture grew.');
      final chunks = BytesBuilder(copy: false);
      await for (final chunk in file.openRead(0, exactSize + 1)) {
        if (chunks.length + chunk.length > exactSize) {
          throw StateError('Fixture grew.');
        }
        chunks.add(chunk);
      }
      bytes = chunks.takeBytes();
    } else {
      bytes = await fixture.access.readAll(maxBytes: exactSize);
    }
    (useLegacy ? legacy : current).add(watch.elapsedMicroseconds);
    expect(bytes.length, exactSize);
  }

  for (var i = 0; i < _rounds; i++) {
    await measure(i.isEven);
    await measure(i.isOdd);
  }
  _print('${fixture.details.name} previous chunked read', fixture, legacy);
  _print('${fixture.details.name} current bounded read', fixture, current);
}

void _print(String name, SelectedFile file, List<int> samples) {
  final sorted = [...samples]..sort();
  String ms(int value) => (value / 1000).toStringAsFixed(2);
  // Deliberately report only generated fixture data, timing and process RSS.
  // ignore: avoid_print
  print(
    'PORTA BENCH $name | ${file.details.byteLength} bytes | '
    'median ${ms(sorted[sorted.length ~/ 2])} ms | '
    'min ${ms(sorted.first)} max ${ms(sorted.last)} ms | '
    'RSS ${ProcessInfo.currentRss} B peak ${ProcessInfo.maxRss} B',
  );
}
