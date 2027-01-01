import 'dart:typed_data';

import '../../../shared/decode_text.dart';
import '../../files/file_router.dart';

/// Extensions of camera RAW files.
const rawExtensions = {
  'dng',
  'cr2',
  'cr3',
  'nef',
  'nrw',
  'arw',
  'sr2',
  'orf',
  'rw2',
  'raf',
  'pef',
  'srw',
};

/// The picture files beyond those every system knows. A file with one of these
/// names that is not what it says is a damaged picture, not an unknown file.
const pictureExtensions = {
  'ico',
  'cur',
  'wbmp',
  'tif',
  'tiff',
  'tga',
  'pbm',
  'pgm',
  'ppm',
  'pnm',
  'qoi',
  'pcx',
  'exr',
  'psd',
  'psb',
  'kra',
  'ora',
  'icns',
  'svg',
  'svgz',
  ...rawExtensions,
};

/// The format of a picture that is not one of the common ones, from the first
/// [bytes] of the file. [extension] is only used where the bytes cannot tell.
ImageFormat? detectOtherPicture(Uint8List bytes, String? extension) {
  bool starts(String text, [int at = 0]) {
    if (bytes.length < at + text.length) return false;
    for (var i = 0; i < text.length; i++) {
      if (bytes[at + i] != text.codeUnitAt(i)) return false;
    }
    return true;
  }

  if (bytes.length < 4) return null;
  final tiff = starts('II*\u0000') || starts('MM\u0000*');
  final raw = rawExtensions.contains(extension);
  if (tiff || starts('II+\u0000') || starts('MM\u0000+')) {
    return raw ? ImageFormat.raw : ImageFormat.tiff;
  }
  // Olympus and Panasonic change TIFF's mark; Fuji and Canon have their own.
  if (starts('IIRO') ||
      starts('IIRS') ||
      starts('MMOR') ||
      starts('IIU\u0000') ||
      starts('FUJIFILMCCD-RAW') ||
      starts('ftypcrx ', 4)) {
    return ImageFormat.raw;
  }
  if (starts('8BPS\u0000') &&
      bytes.length > 5 &&
      (bytes[5] == 1 || bytes[5] == 2)) {
    return ImageFormat.psd;
  }
  if (starts('PK\u0003\u0004') &&
      (starts('mimetypeapplication/x-krita', 30) ||
          starts('mimetypeimage/openraster', 30))) {
    return ImageFormat.layered;
  }
  if (starts('icns') && bytes.length >= 8) return ImageFormat.icns;
  if (starts('v/1\u0001')) return ImageFormat.exr;
  if (starts('qoif') &&
      bytes.length >= 14 &&
      (bytes[12] == 3 || bytes[12] == 4) &&
      bytes[13] <= 1) {
    return ImageFormat.qoi;
  }
  // An icon or a cursor: 1 or 2, a number of pictures, and where the first is.
  if (bytes.length >= 22 &&
      bytes[0] == 0 &&
      bytes[1] == 0 &&
      (bytes[2] == 1 || bytes[2] == 2) &&
      bytes[3] == 0 &&
      bytes[9] == 0) {
    final header = ByteData.sublistView(bytes);
    final count = header.getUint16(4, Endian.little);
    if (count > 0 &&
        count <= 256 &&
        header.getUint32(18, Endian.little) >= 6 + 16 * count) {
      return ImageFormat.ico;
    }
  }
  switch (extension) {
    case 'wbmp' when bytes[0] == 0 && bytes[1] == 0:
      return ImageFormat.wbmp;
    case 'pbm' || 'pgm' || 'ppm' || 'pnm'
        when bytes[0] == 0x50 &&
            bytes[1] >= 0x31 &&
            bytes[1] <= 0x36 &&
            (bytes[2] == 0x20 || (bytes[2] >= 0x09 && bytes[2] <= 0x0d)):
      return ImageFormat.pnm;
    case 'pcx' when bytes[0] == 0x0a && bytes[1] <= 5 && bytes[2] == 1:
      return ImageFormat.pcx;
    case 'tga'
        when bytes.length >= 18 &&
            bytes[1] <= 1 &&
            const {1, 2, 3, 9, 10, 11}.contains(bytes[2]) &&
            const {8, 15, 16, 24, 32}.contains(bytes[16]):
      return ImageFormat.tga;
    case 'svgz' when bytes[0] == 0x1f && bytes[1] == 0x8b:
      return ImageFormat.svg;
    case 'svg' || null:
      return _svg(bytes, named: extension != null) ? ImageFormat.svg : null;
  }
  return null;
}

/// Whether the start of a file reads as SVG. A file named `.svg` may open with
/// a long comment, so any mark-up but a web page will do.
bool _svg(Uint8List bytes, {required bool named}) {
  final text = decodeText(bytes).text.trimLeft().toLowerCase();
  if (text.startsWith('<svg')) return true;
  if (text.startsWith('<?xml') && text.contains('<svg')) return true;
  return named &&
      text.startsWith('<') &&
      !text.startsWith('<!doctype html') &&
      !text.startsWith('<html');
}
