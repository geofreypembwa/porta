import 'dart:convert';
import 'dart:typed_data';

/// What a file looks like from its first bytes, for a file no viewer claims.
/// Null when nothing is recognized. A guess for the person, never a promise:
/// nothing is parsed or run because of it.
String? guessKind(Uint8List bytes) {
  bool at(int offset, String signature) {
    if (bytes.length < offset + signature.length) return false;
    for (var i = 0; i < signature.length; i++) {
      if (bytes[offset + i] != signature.codeUnitAt(i)) return false;
    }
    return true;
  }

  if (at(0, 'PK\x03\x04') || at(0, 'PK\x05\x06')) return 'ZIP archive';
  if (at(0, '\x1f\x8b')) return 'GZIP archive';
  if (at(0, 'BZh')) return 'BZIP2 archive';
  if (at(0, '\xfd7zXZ\x00')) return 'XZ archive';
  if (at(0, '7z\xbc\xaf\x27\x1c')) return '7-Zip archive';
  if (at(0, 'Rar!\x1a\x07')) return 'RAR archive';
  if (at(257, 'ustar')) return 'TAR archive';
  if (at(32769, 'CD001')) return 'Disc image (ISO)';
  if (at(0, '\x7fELF')) return 'Program (ELF)';
  if (at(0, 'MZ')) return 'Windows program';
  if (at(0, 'dex\n')) return 'Android program code';
  if (at(0, '\xca\xfe\xba\xbe')) return 'Java or macOS program';
  if (at(0, 'SQLite format 3\x00')) return 'SQLite database';
  if (at(0, '\xd0\xcf\x11\xe0\xa1\xb1\x1a\xe1')) {
    return 'Office 97–2003 file';
  }
  if (at(0, '%PDF-')) return 'PDF document';
  if (at(0, '{\\rtf')) return 'Rich Text Format';
  if (at(0, '\x00\x01\x00\x00\x00') || at(0, 'OTTO')) return 'Font';
  if (at(0, 'wOFF') || at(0, 'wOF2')) return 'Web font';
  if (at(0, 'II*\x00') || at(0, 'MM\x00*')) return 'TIFF picture';
  if (at(0, '8BPS')) return 'Photoshop picture';
  if (at(0, '\x00\x00\x01\x00')) return 'Icon';
  if (at(0, 'AT&TFORM')) return 'DjVu document';
  if (at(0, 'ITSF')) return 'Windows help file';
  if (at(0, 'MThd')) return 'MIDI music';
  if (at(0, '#!AMR')) return 'AMR recording';
  if (at(0, 'd8:announce')) return 'Torrent';
  if (at(0, '-----BEGIN ')) return 'Key or certificate';
  return null;
}

/// Whether [bytes], the start of a file, read as text: a UTF-16 mark, or no
/// zero byte and hardly any other control byte.
bool looksLikeText(Uint8List bytes) {
  if (bytes.isEmpty) return false;
  if (bytes.length >= 2 &&
      (bytes[0] == 0xff && bytes[1] == 0xfe ||
          bytes[0] == 0xfe && bytes[1] == 0xff)) {
    return true;
  }
  var controls = 0;
  for (final byte in bytes) {
    if (byte == 0) return false;
    // Tab, line feed, form feed, carriage return and escape are ordinary.
    if (byte < 0x20 &&
        byte != 0x09 &&
        byte != 0x0a &&
        byte != 0x0c &&
        byte != 0x0d &&
        byte != 0x1b) {
      controls++;
    }
  }
  return controls * 100 <= bytes.length;
}

/// [bytes] without a UTF-8 character cut in half at the end, which would make
/// the whole of it read as Latin-1.
Uint8List wholeCharacters(Uint8List bytes) {
  for (var back = 1; back <= 3 && back <= bytes.length; back++) {
    final byte = bytes[bytes.length - back];
    if (byte & 0xc0 == 0x80) continue;
    final needed = byte >= 0xf0
        ? 4
        : byte >= 0xe0
        ? 3
        : byte >= 0xc0
        ? 2
        : 1;
    if (needed <= back) return bytes;
    final cut = Uint8List.sublistView(bytes, 0, bytes.length - back);
    // Only for real UTF-8: a Latin-1 file keeps its last letter.
    try {
      utf8.decode(cut);
    } on FormatException {
      return bytes;
    }
    return cut;
  }
  return bytes;
}
