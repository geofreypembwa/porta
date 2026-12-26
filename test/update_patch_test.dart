import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:porta/features/updates/apk_patch.dart';

import '../tool/update_patch_builder.dart';

Uint8List _random(int length, int seed) {
  final random = Random(seed);
  return Uint8List.fromList(List.generate(length, (_) => random.nextInt(256)));
}

/// Something like a rebuilt app: a large part unchanged, a part where every
/// 16th byte moved (as addresses do), and some new code in the middle.
(Uint8List, Uint8List) _builds() {
  final library = _random(60000, 1);
  final code = _random(30000, 2);
  final moved = Uint8List.fromList(code);
  for (var i = 0; i < moved.length; i += 16) {
    moved[i] += 8;
  }
  return (
    Uint8List.fromList([...library, ...code, ...Uint8List(5000)]),
    Uint8List.fromList([
      ...library,
      ...moved.sublist(0, 12000),
      ..._random(700, 3),
      ...moved.sublist(12000),
      ...Uint8List(5000),
    ]),
  );
}

void main() {
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('porta-patch'));
  tearDown(() => folder.deleteSync(recursive: true));

  File file(String name, List<int> bytes) =>
      File('${folder.path}/$name')..writeAsBytesSync(bytes);

  Future<Uint8List> apply(
    Uint8List installed,
    List<int> patch, {
    required Uint8List expected,
  }) async {
    final out = File('${folder.path}/out.apk');
    await applyPatch(
      old: file('old.apk', installed),
      patch: file('update.patch', patch),
      out: out,
      newSha256: '${sha256.convert(expected)}',
    );
    return out.readAsBytesSync();
  }

  Matcher fails(String reason) => throwsA(
    isA<PatchFailure>().having((f) => f.reason, 'reason', contains(reason)),
  );

  test('a patch rebuilds the new file and is far smaller than it', () async {
    final (old, neu) = _builds();
    final patch = buildPatch(old, neu);
    expect(await apply(old, patch, expected: neu), neu);
    // 700 new bytes and the moved addresses, not the 96 KB of the file.
    expect(patch.length, lessThan(3000));
  });

  test('rebuilds awkward pairs exactly', () async {
    final noise = _random(4000, 9);
    final pairs = <(Uint8List, Uint8List)>[
      (Uint8List(0), noise),
      (noise, noise),
      (noise, _random(5000, 10)),
      (Uint8List(3000), Uint8List(9000)),
      (noise, Uint8List.fromList([...noise.sublist(2000), ...noise])),
      (Uint8List.fromList([1]), Uint8List.fromList([1, 2])),
      (noise, noise.sublist(0, 1)),
    ];
    for (final (old, neu) in pairs) {
      expect(await apply(old, buildPatch(old, neu), expected: neu), neu);
    }
  });

  test('a different installed build is refused', () async {
    final (old, neu) = _builds();
    final patch = buildPatch(old, neu);
    final other = Uint8List.fromList(old)..[100] ^= 1;
    await expectLater(
      apply(other, patch, expected: neu),
      fails('different build'),
    );
    expect(File('${folder.path}/out.apk').existsSync(), isFalse);
  });

  test('a result the release does not list is deleted', () async {
    final (old, neu) = _builds();
    final patch = buildPatch(old, neu);
    await expectLater(
      apply(old, patch, expected: old),
      fails('does not match the release'),
    );
    expect(File('${folder.path}/out.apk').existsSync(), isFalse);
  });

  test('damaged, cut short or foreign files are refused', () async {
    final (old, neu) = _builds();
    final patch = buildPatch(old, neu);
    for (final bad in [
      <int>[],
      'not a patch at all'.codeUnits,
      patchMagic.codeUnits,
      patch.sublist(0, patch.length ~/ 2),
      [...patch.sublist(0, 20), ...List.filled(200, 7)],
    ]) {
      await expectLater(
        apply(old, bad, expected: neu),
        throwsA(isA<PatchFailure>()),
      );
      expect(File('${folder.path}/out.apk').existsSync(), isFalse);
    }
  });

  test('a record that reaches outside the files is refused', () async {
    final old = _random(100, 4);
    List<int> u(int value, int bytes) {
      final data = ByteData(8)..setUint64(0, value, Endian.little);
      return data.buffer.asUint8List(0, bytes);
    }

    List<int> patchWith({
      int newSize = 10,
      required int offset,
      required int add,
      int copy = 0,
    }) => [
      ...patchMagic.codeUnits,
      ...gzip.encode([
        ...u(old.length, 8),
        ...sha256.convert(old).bytes,
        ...u(newSize, 8),
        ...List.filled(32, 0),
        ...u(offset, 8),
        ...u(add, 4),
        ...u(copy, 4),
        ...List.filled(64, 0),
      ]),
    ];

    for (final (patch, reason) in [
      (patchWith(offset: 95, add: 10), 'outside'),
      (patchWith(offset: 101, add: 1), 'outside'),
      (patchWith(offset: 0, add: 11), 'outside'),
      (patchWith(offset: 0, add: 0), 'outside'),
      (patchWith(newSize: maxPatchedBytes + 1, offset: 0, add: 1), 'size'),
    ]) {
      await expectLater(
        apply(old, patch, expected: old),
        fails(reason),
      );
    }
  });
}
