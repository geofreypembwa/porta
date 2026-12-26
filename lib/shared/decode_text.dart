import 'dart:convert';
import 'dart:typed_data';

/// Text decoded from a file, with how it was decoded.
class DecodedText {
  const DecodedText(this.text, this.encoding);
  final String text;

  /// "UTF-8", "UTF-16 LE", "UTF-16 BE" or "Latin-1".
  final String encoding;
}

/// Decodes UTF-8 (with or without a byte-order mark) and UTF-16 with a
/// byte-order mark. Bytes that are not valid UTF-8 are decoded as Latin-1
/// and reported, never silently dropped.
DecodedText decodeText(Uint8List bytes) {
  if (bytes.length >= 2 && bytes[0] == 0xff && bytes[1] == 0xfe) {
    return DecodedText(_utf16(bytes, 2, little: true), 'UTF-16 LE');
  }
  if (bytes.length >= 2 && bytes[0] == 0xfe && bytes[1] == 0xff) {
    return DecodedText(_utf16(bytes, 2, little: false), 'UTF-16 BE');
  }
  final start =
      bytes.length >= 3 &&
          bytes[0] == 0xef &&
          bytes[1] == 0xbb &&
          bytes[2] == 0xbf
      ? 3
      : 0;
  try {
    return DecodedText(
      utf8.decode(Uint8List.sublistView(bytes, start)),
      'UTF-8',
    );
  } on FormatException {
    return DecodedText(
      latin1.decode(Uint8List.sublistView(bytes, start)),
      'Latin-1',
    );
  }
}

String _utf16(Uint8List bytes, int start, {required bool little}) {
  final units = <int>[];
  for (var i = start; i + 1 < bytes.length; i += 2) {
    units.add(
      little ? bytes[i] | bytes[i + 1] << 8 : bytes[i] << 8 | bytes[i + 1],
    );
  }
  return String.fromCharCodes(units);
}
