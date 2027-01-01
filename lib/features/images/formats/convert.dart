import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import '../../../shared/load_gate.dart';
import '../../files/file_router.dart';
import 'camera_raw.dart';
import 'containers.dart';
import 'library_formats.dart';
import 'pixels.dart';
import 'plain_formats.dart';
import 'psd.dart';
import 'svg.dart';
import 'tiff.dart';

export 'pixels.dart' show PictureError, PictureTrouble;

/// A picture in a format the engine reads, made from one it does not.
class ConvertedPicture {
  const ConvertedPicture(this.bytes, {this.note});

  /// JPEG, PNG or BMP.
  final Uint8List bytes;

  /// Says when this is not the whole of what the file holds.
  final String? note;
}

/// The formats PORTA reads itself. The rest go to the engine as they are.
const formatsPortaReads = {
  ImageFormat.tiff,
  ImageFormat.tga,
  ImageFormat.pnm,
  ImageFormat.qoi,
  ImageFormat.pcx,
  ImageFormat.psd,
  ImageFormat.layered,
  ImageFormat.icns,
  ImageFormat.raw,
  ImageFormat.exr,
  ImageFormat.svg,
};

const _rawNote = 'The preview the camera stored. PORTA does not develop RAW.';
const _smallNote = 'The small preview saved in the file.';

/// Reads [bytes] on the calling isolate. Prefer [convertPicture].
ConvertedPicture convertNow(ImageFormat format, Uint8List bytes) {
  try {
    ConvertedPicture drawn(Pixels pixels) => ConvertedPicture(pixels.toBmp());
    ConvertedPicture found(Found found) => ConvertedPicture(
      found.encoded ?? found.pixels!.toBmp(),
      note: found.small ? _smallNote : null,
    );
    return switch (format) {
      ImageFormat.tiff => drawn(_tiff(bytes)),
      ImageFormat.exr => drawn(readExr(bytes)),
      ImageFormat.tga => drawn(readTga(bytes)),
      ImageFormat.pnm => drawn(readPnm(bytes)),
      ImageFormat.qoi => drawn(readQoi(bytes)),
      ImageFormat.pcx => drawn(readPcx(bytes)),
      ImageFormat.psd => found(readPsd(bytes)),
      ImageFormat.layered => found(readLayered(bytes)),
      ImageFormat.icns => found(readIcns(bytes)),
      ImageFormat.raw => ConvertedPicture(
        readRawPreview(bytes),
        note: _rawNote,
      ),
      _ => ConvertedPicture(bytes),
    };
  } on PictureError {
    rethrow;
  } catch (_) {
    // A read past the end, or anything else a broken file causes.
    throw PictureError.damaged;
  }
}

/// PORTA's own reader first: it turns pictures the right way and reads small
/// palettes. What it does not know goes to the `image` package.
Pixels _tiff(Uint8List bytes) {
  try {
    return readTiff(bytes);
  } on PictureError catch (error) {
    if (error.trouble != PictureTrouble.notRead) rethrow;
    try {
      return readTiffFallback(bytes, orientation: tiffOrientation(bytes));
    } catch (_) {
      throw PictureError.notRead;
    }
  }
}

/// Two large pictures at a time are as much as a phone should hold.
final _gate = LoadGate(2);

/// [convertNow] away from the screen's thread. Throws [PictureError].
///
/// A drawing (SVG) has no size of its own, so it is drawn with [edge] pixels
/// on its longest side; other formats keep the file's size.
Future<ConvertedPicture> convertPicture(
  ImageFormat format,
  Uint8List bytes, {
  int? edge,
}) async {
  final turn = Completer<void>();
  _gate.enter(turn.complete);
  await turn.future;
  try {
    // The engine draws SVG, so that one stays on this isolate.
    if (format == ImageFormat.svg) {
      return ConvertedPicture(
        edge == null ? await readSvg(bytes) : await readSvg(bytes, edge: edge),
      );
    }
    return await _elsewhere(format, bytes);
  } finally {
    _gate.leave();
  }
}

// On its own, so the isolate is given nothing but these two.
Future<ConvertedPicture> _elsewhere(ImageFormat format, Uint8List bytes) =>
    Isolate.run(() => convertNow(format, bytes));
