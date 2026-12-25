import 'dart:math' as math;
import 'dart:ui' as ui;

import '../files/file_access.dart';
import '../files/system_file_picker.dart';
import '../images/data/image_platform.dart';
import '../images/viewer_image.dart' show maxImageBytes, maxImagePixels;
import '../library/local_library.dart';
import 'pdf_page_tools.dart';

/// The picture types PORTA can put on a PDF page.
const pdfPictureExtensions = {
  'jpg',
  'jpeg',
  'png',
  'gif',
  'webp',
  'bmp',
  'heic',
  'heif',
};

/// The longest edge kept, in pixels: about 170 dots per inch on A4, sharp
/// enough to read a photographed page without making a huge file.
const _maxEdge = 2000;

/// A4, in points.
const _a4Short = 595.0;
const _a4Long = 842.0;

/// The page for a picture of [width] by [height]: the picture's own shape, as
/// large as fits on A4 turned the same way, so there is no empty border.
({double width, double height}) picturePageSize(int width, int height) {
  final wide = width > height;
  final scale = math.min(
    (wide ? _a4Long : _a4Short) / width,
    (wide ? _a4Short : _a4Long) / height,
  );
  return (width: width * scale, height: height * scale);
}

/// Reads [file] as a page picture, the right way up and on white. The picture
/// is written anew, so its place, camera and date are not in the PDF.
Future<PdfPicture> pictureForPdf(
  LibraryFile file,
  ImagePlatform platform,
) async {
  final name = file.details.name;
  final ui.Image image;
  try {
    image = await _read(file);
  } on Exception {
    throw PdfToolException('“$name” could not be read, so no PDF was made.');
  }
  try {
    final pixels = await image.toByteData();
    final jpeg = pixels == null
        ? null
        : await platform.encodeJpeg(
            pixels.buffer.asUint8List(),
            width: image.width,
            height: image.height,
            // No source, so nothing about the photo is copied along.
            source: Uri(),
          );
    if (jpeg == null) {
      throw PdfToolException('“$name” could not be put on a page.');
    }
    final page = picturePageSize(image.width, image.height);
    return PdfPicture(jpeg, width: page.width, height: page.height);
  } finally {
    image.dispose();
  }
}

Future<ui.Image> _read(LibraryFile file) async {
  final selected = await reopenFile(file.reference, file.details);
  if (selected == null) {
    throw const FileReadException(FileReadFailure.inaccessible);
  }
  final ui.ImmutableBuffer buffer;
  try {
    buffer = await ui.ImmutableBuffer.fromUint8List(
      await selected.access.readAll(maxBytes: maxImageBytes),
    );
  } finally {
    await selected.releaseSelection?.call();
  }
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  ui.Image? decoded;
  try {
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    final width = descriptor.width;
    final height = descriptor.height;
    if (width <= 0 || height <= 0 || width * height > maxImagePixels) {
      throw const FileReadException(FileReadFailure.tooLarge);
    }
    final scale = math.min(1.0, _maxEdge / math.max(width, height));
    codec = await descriptor.instantiateCodec(
      targetWidth: math.max(1, (width * scale).round()),
      targetHeight: math.max(1, (height * scale).round()),
    );
    decoded = (await codec.getNextFrame()).image;
    // JPEG has no transparency; see-through parts become white, not black.
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder)
      ..drawColor(const ui.Color(0xFFFFFFFF), ui.BlendMode.src)
      ..drawImage(decoded, ui.Offset.zero, ui.Paint());
    final picture = recorder.endRecording();
    try {
      return await picture.toImage(decoded.width, decoded.height);
    } finally {
      picture.dispose();
    }
  } finally {
    decoded?.dispose();
    codec?.dispose();
    descriptor?.dispose();
    buffer.dispose();
  }
}
