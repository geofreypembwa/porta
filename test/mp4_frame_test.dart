import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:porta/features/audio/domain/tag_reader.dart';
import 'package:porta/features/video/data/mp4_frame.dart';

List<int> _box(String type, List<int> body) => [
  ...(ByteData(4)..setUint32(0, body.length + 8)).buffer.asUint8List(),
  ...type.codeUnits,
  ...body,
];

/// A version 0 track header with a size and the matrix's first two numbers.
List<int> _track(int width, int height, {int a = 1, int b = 0}) {
  final data = ByteData(84)
    ..setInt32(40, a << 16)
    ..setInt32(44, b << 16)
    ..setUint32(76, width << 16)
    ..setUint32(80, height << 16);
  return _box('trak', _box('tkhd', data.buffer.asUint8List()));
}

Future<Object?> _read(List<int> tracks) => readMp4Frame(
  MemoryTagSource(
    Uint8List.fromList([
      ..._box('ftyp', 'isom'.codeUnits),
      ..._box('mdat', List.filled(40, 0)),
      ..._box('moov', tracks),
    ]),
  ),
);

void main() {
  test('reads the picture track, not the sound track', () async {
    expect(await _read([..._track(0, 0), ..._track(540, 960)]), (
      width: 540,
      height: 960,
      rotation: 0,
    ));
  });

  test('reads a quarter turn', () async {
    expect(await _read(_track(1920, 1080, a: 0, b: 1)), (
      width: 1920,
      height: 1080,
      rotation: 90,
    ));
  });

  test('gives nothing for another or a damaged file', () async {
    expect(
      await readMp4Frame(MemoryTagSource(Uint8List.fromList([26, 69, 223]))),
      isNull,
    );
    expect(await _read([0, 0, 0, 200, ...'trak'.codeUnits]), isNull);
  });
}
