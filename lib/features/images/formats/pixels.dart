import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Pieces shared by PORTA's own picture readers. Every file they get is
/// untrusted: a size is checked before memory is asked for it, and a read past
/// the end of a file throws, which `convertNow` reports as a damaged picture.

/// Why a reader could not show a file.
enum PictureTrouble {
  damaged,
  tooLarge,

  /// A kind of compression or layout the reader does not know.
  notRead,

  /// A file that should hold a picture made for showing, and does not.
  noPreview,
}

class PictureError implements Exception {
  const PictureError(this.trouble);

  final PictureTrouble trouble;

  static const damaged = PictureError(PictureTrouble.damaged);
  static const tooLarge = PictureError(PictureTrouble.tooLarge);
  static const notRead = PictureError(PictureTrouble.notRead);
  static const noPreview = PictureError(PictureTrouble.noPreview);
}

/// The most a reader draws, and the longest side it accepts: the same limits
/// as the viewer's for pictures other than JPEG.
const maxReadPixels = 50 * 1000 * 1000;
const maxReadEdge = 32768;

void checkSize(int width, int height) {
  if (width <= 0 || height <= 0) throw PictureError.damaged;
  if (width > maxReadEdge ||
      height > maxReadEdge ||
      width * height > maxReadPixels) {
    throw PictureError.tooLarge;
  }
}

/// A picture being drawn: four bytes a pixel, red first, not premultiplied.
class Pixels {
  factory Pixels(int width, int height) {
    checkSize(width, height);
    return Pixels._(width, height, Uint8List(width * height * 4));
  }

  Pixels._(this.width, this.height, this.rgba);

  /// Pixels already drawn, in the same order.
  factory Pixels.of(int width, int height, Uint8List rgba) {
    checkSize(width, height);
    if (rgba.length != width * height * 4) throw PictureError.damaged;
    return Pixels._(width, height, rgba);
  }

  final int width;
  final int height;
  final Uint8List rgba;

  /// [index] counts pixels along the rows from the top left.
  void put(int index, int red, int green, int blue, [int alpha = 255]) {
    final at = index * 4;
    rgba[at] = red;
    rgba[at + 1] = green;
    rgba[at + 2] = blue;
    rgba[at + 3] = alpha;
  }

  /// A BMP every Flutter engine reads: 32 bits with an alpha mask, top down.
  Uint8List toBmp() {
    const header = 14 + 108;
    final out = Uint8List(header + rgba.length);
    ByteData.sublistView(out, 0, header)
      ..setUint16(0, 0x424d)
      ..setUint32(2, out.length, Endian.little)
      ..setUint32(10, header, Endian.little)
      ..setUint32(14, 108, Endian.little)
      ..setInt32(18, width, Endian.little)
      ..setInt32(22, -height, Endian.little)
      ..setUint16(26, 1, Endian.little)
      ..setUint16(28, 32, Endian.little)
      ..setUint32(30, 3, Endian.little) // Bit fields.
      ..setUint32(34, rgba.length, Endian.little)
      ..setUint32(54, 0x00ff0000, Endian.little)
      ..setUint32(58, 0x0000ff00, Endian.little)
      ..setUint32(62, 0x000000ff, Endian.little)
      ..setUint32(66, 0xff000000, Endian.little)
      ..setUint32(70, 0x73524742, Endian.little); // sRGB.
    for (var i = 0; i < rgba.length; i += 4) {
      out[header + i] = rgba[i + 2];
      out[header + i + 1] = rgba[i + 1];
      out[header + i + 2] = rgba[i];
      out[header + i + 3] = rgba[i + 3];
    }
    return out;
  }
}

/// [inflate] for gzip, which `.svgz` files are.
Uint8List inflateGzip(List<int> packed, int limit) {
  final sink = _Bounded(limit);
  try {
    gzip.decoder.startChunkedConversion(sink)
      ..add(packed)
      ..close();
  } on FormatException {
    throw PictureError.damaged;
  }
  return sink.bytes.takeBytes();
}

/// Unpacks deflate data, giving up as soon as it grows past [limit] bytes, so
/// a small file cannot fill the memory.
Uint8List inflate(List<int> packed, int limit, {bool raw = false}) {
  final sink = _Bounded(limit);
  try {
    ZLibDecoder(raw: raw).startChunkedConversion(sink)
      ..add(packed)
      ..close();
  } on FormatException {
    throw PictureError.damaged;
  }
  return sink.bytes.takeBytes();
}

class _Bounded extends ByteConversionSink {
  _Bounded(this.limit);

  final int limit;
  final bytes = BytesBuilder();

  @override
  void add(List<int> chunk) {
    if (bytes.length + chunk.length > limit) throw PictureError.tooLarge;
    bytes.add(chunk);
  }

  @override
  void close() {}
}
