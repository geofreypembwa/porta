import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:office_viewer/office_viewer.dart' as office;
import 'package:office_viewer_engine_dart/office_viewer_engine_dart.dart';
import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/files/file_router.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const source = String.fromEnvironment('PORTA_OFFICE_SAMPLE_DIR');
  const output = String.fromEnvironment('PORTA_OFFICE_IMAGE_DIR');
  test('measure local Office admission and bounded page rendering', () async {
    final files =
        Directory(source)
            .listSync()
            .whereType<File>()
            .where(
              (file) => RegExp(
                r'\.(docx?|xlsx?|pptx?)$',
                caseSensitive: false,
              ).hasMatch(file.path),
            )
            .toList()
          ..sort((a, b) => a.path.compareTo(b.path));
    expect(files, isNotEmpty);
    final engine = DartOfficeEngine();
    for (final (index, file) in files.indexed) {
      final details = FileDetails(name: file.uri.pathSegments.last);
      final label = 'sample-${index + 1}.${details.extension}';
      final watch = Stopwatch()..start();
      final route = await routeFile(
        SelectedFile(details: details, access: LocalFileAccess(file.path)),
      );
      if (route case OfficeRoute(:final document?)) {
        final handle = await engine.open(
          office.DocumentSource.bytes(
            document.bytes,
            fileName: 'fixture.${document.kind.label.toLowerCase()}',
          ),
        );
        try {
          final tested = [
            handle.parts.first,
            if (handle.parts.length > 1) handle.parts.last,
          ];
          for (final part in tested) {
            final region =
                ui.Offset.zero &
                ui.Size(
                  math.min(720, part.size.width),
                  math.min(900, part.size.height),
                );
            final tile = await handle.renderTile(
              office.TileRequest(
                partIndex: part.index,
                region: region,
                scale: 0.75,
              ),
            );
            expect(tile.width, greaterThan(0));
            expect(tile.height, greaterThan(0));
            if (output.isNotEmpty) {
              final completer = Completer<ui.Image>();
              ui.decodeImageFromPixels(
                tile.rgba,
                tile.width,
                tile.height,
                ui.PixelFormat.rgba8888,
                completer.complete,
              );
              final image = await completer.future;
              try {
                final png = await image.toByteData(
                  format: ui.ImageByteFormat.png,
                );
                await File('$output/$label-${part.index}.png').writeAsBytes(
                  png!.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
                );
              } finally {
                image.dispose();
              }
            }
          }
          // The probe uses local aliases and logs neither paths nor document text.
          stdout.writeln(
            'OFFICE $label rendered parts=${handle.parts.length} omittedImages=${document.omittedImages} first-and-last tiles ms=${watch.elapsedMilliseconds}',
          );
        } finally {
          await handle.close();
        }
      } else {
        final reason = switch (route) {
          OfficeProblemRoute(:final issue) => issue.name,
          MetadataRoute(:final issue) => issue.name,
          _ => route.runtimeType.toString(),
        };
        stdout.writeln(
          'OFFICE $label rejected reason=$reason ms=${watch.elapsedMilliseconds}',
        );
      }
    }
  }, skip: source.isEmpty);
}
