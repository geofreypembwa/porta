import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../files/file_access.dart';
import '../files/file_router.dart';
import 'exif_info.dart';
import 'formats/convert.dart';

enum ImageOpenProblem implements Exception {
  empty('This image file is empty.'),
  inaccessible('The image could not be read. Choose it again and try again.'),
  tooLarge('This image exceeds the current viewer’s size limit.'),
  changed('The file changed or no longer matches the detected image format.'),
  unknown('PORTA can’t show this kind of picture yet.'),
  unsupported(
    'This HEIC photo can’t be shown here. It is damaged, or this system has no '
    'HEIC support (Android needs version 9 or later).',
  ),
  unsupportedAvif(
    'This AVIF picture can’t be shown here. It is damaged, or this system has '
    'no AVIF support (Android needs version 12 or later).',
  ),
  notRead(
    'PORTA can’t read the way this picture is packed yet. The file is not '
    'changed.',
  ),
  noPreview(
    'This file holds no picture that PORTA can show. It may need the app that '
    'made it.',
  ),
  corrupt('This image is damaged or could not be decoded.');

  const ImageOpenProblem(this.message);
  final String message;
}

class ViewerImage {
  const ViewerImage(
    this.provider,
    this.width,
    this.height, {
    ImageProvider? preview,
    this.exif = ExifInfo.empty,
    this.reduced = false,
    this.animated = false,
    this.note,
  }) : preview = preview ?? provider;

  final ImageProvider provider;

  /// A lighter version for a page that is waiting beside the current one.
  final ImageProvider preview;
  final int width;
  final int height;
  final ExifInfo exif;

  /// True when the picture is shown at a lower resolution than the file's.
  final bool reduced;

  /// True for a picture that moves. A saved copy would hold one frame of it.
  final bool animated;

  /// Says when what is shown is not the whole of what the file holds.
  final String? note;
}

/// Limits for untrusted image files. Large pictures are decoded at reduced
/// size (the longest edge is capped at [_maxDecodeEdge]); these caps keep a
/// damaged or hostile header from asking for more memory than a phone has.
const maxImageBytes = 64 * 1024 * 1024;
const maxImagePixels = 120 * 1000 * 1000;
const _maxOtherPixels = 50 * 1000 * 1000;
const _maxImageEdge = 32768;
const _maxDecodeEdge = 4096;
const _maxPreviewEdge = 1600;

/// Why a picture of [format] that would not decode could not be shown.
ImageOpenProblem decodeProblem(ImageFormat format) => switch (format) {
  ImageFormat.heic => ImageOpenProblem.unsupported,
  ImageFormat.avif => ImageOpenProblem.unsupportedAvif,
  _ => ImageOpenProblem.corrupt,
};

/// Whether PORTA claims HEIC and AVIF on this system. The system does the
/// decoding: Android (HEIC from version 9, AVIF from 12), iOS and macOS. Linux
/// and Windows have none.
bool get systemPicturesSupported =>
    Platform.isAndroid || Platform.isIOS || Platform.isMacOS;

Future<ViewerImage> loadViewerImage(
  SelectedFile file,
  ImageFormat format,
) async {
  final Uint8List bytes;
  try {
    bytes = await file.access.readAll(maxBytes: maxImageBytes);
  } on FileReadException catch (error) {
    throw error.failure == FileReadFailure.tooLarge
        ? ImageOpenProblem.tooLarge
        : ImageOpenProblem.inaccessible;
  }

  if (bytes.isEmpty) throw ImageOpenProblem.empty;
  if (detectImageFormat(bytes, extension: file.details.extension) != format) {
    throw ImageOpenProblem.changed;
  }

  // What the engine is given: the file itself, or PORTA's reading of it.
  var shown = bytes;
  String? note;
  if (formatsPortaReads.contains(format)) {
    try {
      final converted = await convertPicture(format, bytes);
      shown = converted.bytes;
      note = converted.note;
    } on PictureError catch (error) {
      throw switch (error.trouble) {
        PictureTrouble.damaged => ImageOpenProblem.corrupt,
        PictureTrouble.tooLarge => ImageOpenProblem.tooLarge,
        PictureTrouble.notRead => ImageOpenProblem.notRead,
        PictureTrouble.noPreview => ImageOpenProblem.noPreview,
      };
    }
  }
  final jpeg = detectImageFormat(shown) == ImageFormat.jpeg;

  final buffer = await ui.ImmutableBuffer.fromUint8List(shown);
  try {
    final descriptor = await ui.ImageDescriptor.encoded(buffer);
    try {
      final width = descriptor.width;
      final height = descriptor.height;
      if (width <= 0 || height <= 0) throw ImageOpenProblem.corrupt;
      final pixelLimit = jpeg ? maxImagePixels : _maxOtherPixels;
      if (width > _maxImageEdge ||
          height > _maxImageEdge ||
          width * height > pixelLimit) {
        throw ImageOpenProblem.tooLarge;
      }

      // Only these three can move; asking reads the frames, not their pixels.
      var animated = false;
      if (const {
        ImageFormat.gif,
        ImageFormat.png,
        ImageFormat.webp,
      }.contains(format)) {
        final codec = await descriptor.instantiateCodec();
        animated = codec.frameCount > 1;
        codec.dispose();
      }

      final largest = math.max(width, height);
      final source = MemoryImage(shown);
      ImageProvider<Object> within(int edge) => largest <= edge
          ? source
          : ResizeImage(
              source,
              width: math.max(1, (width * edge / largest).round()),
              height: math.max(1, (height * edge / largest).round()),
            );
      return ViewerImage(
        within(_maxDecodeEdge),
        width,
        height,
        preview: within(_maxPreviewEdge),
        // A camera's preview carries the facts of the picture too.
        exif: jpeg ? readExif(shown) : ExifInfo.empty,
        reduced: largest > _maxDecodeEdge,
        animated: animated,
        note: note,
      );
    } finally {
      descriptor.dispose();
    }
  } on ImageOpenProblem {
    rethrow;
  } on Exception {
    throw decodeProblem(format);
  } finally {
    buffer.dispose();
  }
}
