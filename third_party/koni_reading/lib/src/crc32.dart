// Written for PORTA.
import 'dart:typed_data';

final Uint32List _table = Uint32List.fromList([
  for (var n = 0; n < 256; n++)
    () {
      var c = n;
      for (var k = 0; k < 8; k++) {
        c = c & 1 == 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
      }
      return c;
    }(),
]);

/// The CRC-32 that 7z keeps, of `bytes[start..end)`.
int crc32(Uint8List bytes, [int start = 0, int? end]) {
  var crc = 0xffffffff;
  for (var i = start; i < (end ?? bytes.length); i++) {
    crc = _table[(crc ^ bytes[i]) & 0xff] ^ (crc >>> 8);
  }
  return crc ^ 0xffffffff;
}
