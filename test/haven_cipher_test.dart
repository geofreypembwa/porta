@TestOn('linux')
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:porta/features/haven/linux/haven_cipher.dart';
import 'package:porta/features/haven/linux/libcrypto.dart';

Uint8List _hex(String text) => Uint8List.fromList([
  for (var i = 0; i < text.length; i += 2)
    int.parse(text.substring(i, i + 2), radix: 16),
]);

void main() {
  final crypto = LibCrypto.load()!;
  final cipher = HavenCipher(crypto);
  final key = cipher.randomBytes(32);
  late Directory folder;

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('porta-cipher-');
  });
  tearDown(() => folder.delete(recursive: true));

  Uint8List bytes(int length) =>
      Uint8List.fromList([for (var i = 0; i < length; i++) i * 31 % 251]);

  Future<File> encrypt(Uint8List content, [String name = 'a']) async {
    final source = File('${folder.path}/$name.plain');
    await source.writeAsBytes(content);
    final target = File('${folder.path}/$name.data');
    await cipher.encryptFile(source, target, key);
    return target;
  }

  Future<List<int>> decrypt(File file, [Uint8List? with_]) async => [
    await for (final piece in cipher.decrypt(file, with_ ?? key)) ...piece,
  ];

  final mismatch = throwsA(isA<CryptoMismatch>());

  test('it is AES-256-GCM, as the published test values have it', () {
    // NIST's GCM test case 14: one zero block under a zero key.
    final sealed = crypto.seal(Uint8List(32), Uint8List(12), Uint8List(16));
    expect(
      sealed,
      _hex(
        'cea7403d4d606b6e074ec5d3baf39d18'
        'd0d1c8a799996bf0265b98b5d48ab919',
      ),
    );
    expect(crypto.open(Uint8List(32), Uint8List(12), sealed), Uint8List(16));
  });

  test('a missing library gives nothing to encrypt with', () {
    expect(LibCrypto.load(['libporta-none.so']), isNull);
  });

  test('files of every shape come back, and their size is known', () async {
    const chunk = HavenCipher.chunk;
    for (final length in [0, 1, chunk - 1, chunk, chunk + 1, 2 * chunk + 7]) {
      final content = bytes(length);
      final file = await encrypt(content, '$length');
      expect(await decrypt(file), content, reason: '$length');
      expect(
        HavenCipher.openedLength(await file.length()),
        length,
        reason: '$length',
      );
    }
  });

  test('the same file is written differently each time', () async {
    final a = await (await encrypt(bytes(100), 'a')).readAsBytes();
    final b = await (await encrypt(bytes(100), 'b')).readAsBytes();
    expect(a.sublist(HavenCipher.headerBytes), isNot(containsAll(bytes(100))));
    expect(a, isNot(b));
  });

  test('another key, a changed byte or a cut end is noticed', () async {
    const chunk = HavenCipher.chunk;
    final file = await encrypt(bytes(2 * chunk + 7));
    final written = await file.readAsBytes();
    await expectLater(decrypt(file, cipher.randomBytes(32)), mismatch);

    for (final at in [0, 12, HavenCipher.headerBytes + 5, written.length - 1]) {
      await file.writeAsBytes(Uint8List.fromList(written)..[at] ^= 1);
      await expectLater(decrypt(file), mismatch, reason: 'byte $at');
    }
    // Cut after a whole piece: only the "last piece" mark can tell.
    await file.writeAsBytes(
      written.sublist(0, HavenCipher.headerBytes + chunk + 16),
    );
    await expectLater(decrypt(file), mismatch);

    // The first two pieces exchanged.
    const piece = chunk + 16;
    final head = HavenCipher.headerBytes;
    await file.writeAsBytes([
      ...written.sublist(0, head),
      ...written.sublist(head + piece, head + 2 * piece),
      ...written.sublist(head, head + piece),
      ...written.sublist(head + 2 * piece),
    ]);
    await expectLater(decrypt(file), mismatch);
  });

  test('a record opens only with its key and for its own use', () {
    final sealed = cipher.sealBytes(key, bytes(40), use: 'record');
    expect(cipher.openBytes(key, sealed, use: 'record'), bytes(40));
    expect(() => cipher.openBytes(key, sealed, use: 'key'), mismatch);
    expect(
      () => cipher.openBytes(cipher.randomBytes(32), sealed, use: 'record'),
      mismatch,
    );
  });
}
