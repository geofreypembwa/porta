import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../files/file_operations.dart';
import '../../library/local_library.dart';
import '../data/image_platform.dart';

class CopyFailure implements Exception {
  const CopyFailure(this.message);
  final String message;
}

/// What kind of copy to make. [edge] is the longest side in pixels, or null
/// for the size the picture has.
typedef CopyChoice = ({int? edge, bool jpeg});

const _sizes = [2048, 1280, 640];

/// Writes a copy of [picture] beside [file] and returns where it is. The
/// original is only read. A JPEG, which only Android writes, has no
/// transparency, so clear parts become white.
Future<Uri> saveCopy({
  required LibraryFile file,
  required ui.Image picture,
  required CopyChoice choice,
  required ImagePlatform platform,
}) async {
  final longest = math.max(picture.width, picture.height);
  final scale = switch (choice.edge) {
    final edge? when edge < longest => edge / longest,
    _ => 1.0,
  };
  final width = math.max(1, (picture.width * scale).round());
  final height = math.max(1, (picture.height * scale).round());
  Uint8List? bytes;
  ui.Image? result;
  try {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final area = Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble());
    if (choice.jpeg) canvas.drawRect(area, Paint()..color = Colors.white);
    canvas.drawImageRect(
      picture,
      Rect.fromLTWH(0, 0, picture.width.toDouble(), picture.height.toDouble()),
      area,
      Paint()..filterQuality = FilterQuality.high,
    );
    final drawing = recorder.endRecording();
    result = await drawing.toImage(width, height);
    drawing.dispose();
    if (choice.jpeg) {
      final pixels = await result.toByteData();
      if (pixels != null) {
        bytes = await platform.encodeJpeg(
          pixels.buffer.asUint8List(),
          width: width,
          height: height,
          source: file.reference,
        );
      }
    } else {
      bytes = (await result.toByteData(format: ui.ImageByteFormat.png))?.buffer
          .asUint8List();
    }
  } on Exception {
    bytes = null;
  } finally {
    result?.dispose();
  }
  if (bytes == null) {
    throw const CopyFailure(
      'PORTA couldn’t make the copy. The original is unchanged.',
    );
  }
  final name = file.details.name;
  final dot = name.lastIndexOf('.');
  final stem = dot > 0 ? name.substring(0, dot) : name;
  final size = scale < 1 ? ' ${choice.edge}px' : '';
  try {
    return await FileOperations.saveNewNextTo(
      file.reference,
      '$stem$size.${choice.jpeg ? 'jpg' : 'png'}',
      bytes,
    );
  } on FileOperationException catch (error) {
    throw CopyFailure(error.message);
  }
}

/// Asks what size and type the copy should be. Null when the person leaves.
Future<CopyChoice?> chooseCopy(
  BuildContext context, {
  required int width,
  required int height,
  required bool canWriteJpeg,
}) {
  var jpeg = canWriteJpeg;
  int? edge;
  final longest = math.max(width, height);
  return showModalBottomSheet<CopyChoice>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheet) => StatefulBuilder(
      builder: (context, set) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 12,
            children: [
              Text(
                'Save a copy',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const Text('Longest side'),
              Wrap(
                spacing: 8,
                children: [
                  ChoiceChip(
                    label: Text('$longest px, as shown'),
                    selected: edge == null,
                    onSelected: (_) => set(() => edge = null),
                  ),
                  for (final size in _sizes)
                    if (size < longest)
                      ChoiceChip(
                        label: Text('$size px'),
                        selected: edge == size,
                        onSelected: (_) => set(() => edge = size),
                      ),
                ],
              ),
              if (canWriteJpeg)
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: true, label: Text('JPEG')),
                    ButtonSegment(value: false, label: Text('PNG')),
                  ],
                  selected: {jpeg},
                  onSelectionChanged: (value) => set(() => jpeg = value.single),
                ),
              const Text(
                'The original stays as it is. The copy does not say where the '
                'picture was taken.',
              ),
              FilledButton(
                onPressed: () =>
                    Navigator.of(sheet).pop((edge: edge, jpeg: jpeg)),
                child: const Text('Save copy'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// The decoded picture behind [provider]. The caller disposes of it.
Future<ui.Image> decodedPicture(ImageProvider provider) {
  final done = Completer<ui.Image>();
  final stream = provider.resolve(ImageConfiguration.empty);
  late final ImageStreamListener listener;
  listener = ImageStreamListener(
    (info, _) {
      if (!done.isCompleted) done.complete(info.image.clone());
      info.dispose();
      stream.removeListener(listener);
    },
    onError: (error, _) {
      if (!done.isCompleted) {
        done.completeError(const CopyFailure('The picture could not be read.'));
      }
      stream.removeListener(listener);
    },
  );
  stream.addListener(listener);
  return done.future;
}
