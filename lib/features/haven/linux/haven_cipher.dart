import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'libcrypto.dart';

/// How Linux Haven writes a file: the bytes are useless without Haven's key,
/// and any change to them is noticed.
///
/// A file is `PORTAHV1`, 32 random bytes, then the content in pieces of 1 MiB,
/// each sealed on its own. The random bytes give every file its own key, and a
/// piece's number and "is the last one" are part of its nonce, so pieces cannot
/// be moved, dropped or cut off.
class HavenCipher {
  HavenCipher(this.crypto, {Random? random})
    : _random = random ?? Random.secure();

  final LibCrypto crypto;
  final Random _random;

  static const chunk = 1 << 20;
  static const saltBytes = 32;
  static final _magic = ascii.encode('PORTAHV1');
  static final headerBytes = _magic.length + saltBytes;
  static const _sealedChunk = chunk + LibCrypto.tagBytes;

  Uint8List randomBytes(int count) => Uint8List.fromList([
    for (var i = 0; i < count; i++) _random.nextInt(256),
  ]);

  /// Short data, such as a file's record or a wrapped key.
  Uint8List sealBytes(Uint8List key, Uint8List plain, {required String use}) {
    final salt = randomBytes(saltBytes);
    return Uint8List.fromList([
      ...salt,
      ...crypto.seal(_derive(key, salt, use), _nonce(0, true), plain),
    ]);
  }

  /// Throws [CryptoMismatch] for another key, another [use] or changed data.
  Uint8List openBytes(Uint8List key, Uint8List sealed, {required String use}) {
    if (sealed.length < saltBytes) throw const CryptoMismatch();
    final salt = Uint8List.sublistView(sealed, 0, saltBytes);
    return crypto.open(
      _derive(key, salt, use),
      _nonce(0, true),
      Uint8List.sublistView(sealed, saltBytes),
    );
  }

  /// The size of [sealedLength] bytes once opened.
  static int openedLength(int sealedLength) {
    final body = sealedLength - headerBytes;
    if (body < LibCrypto.tagBytes) throw const CryptoMismatch();
    final pieces = (body + _sealedChunk - 1) ~/ _sealedChunk;
    return body - pieces * LibCrypto.tagBytes;
  }

  /// Writes [source], encrypted, into [target]. [onBytes] hears how many of
  /// the source's bytes are done, and may throw to stop.
  Future<void> encryptFile(
    File source,
    File target,
    Uint8List key, {
    void Function(int bytes)? onBytes,
  }) async {
    final salt = randomBytes(saltBytes);
    final fileKey = _derive(key, salt, 'file');
    final from = await source.open();
    try {
      final to = await target.open(mode: FileMode.writeOnly);
      try {
        await to.writeFrom(_magic);
        await to.writeFrom(salt);
        var bytes = await _fill(from, chunk);
        for (var number = 0; ; number++) {
          // Read ahead, to know whether this piece is the last.
          final next = await _fill(from, chunk);
          final last = next.isEmpty;
          await to.writeFrom(crypto.seal(fileKey, _nonce(number, last), bytes));
          onBytes?.call(bytes.length);
          if (last) break;
          bytes = next;
        }
        await to.flush();
      } finally {
        await to.close();
      }
    } finally {
      await from.close();
    }
  }

  /// Reads [source] piece by piece, checked and decrypted. Throws
  /// [CryptoMismatch] at the first piece that is not as it was written.
  Stream<Uint8List> decrypt(File source, Uint8List key) async* {
    final from = await source.open();
    try {
      final header = await _fill(from, headerBytes);
      if (header.length != headerBytes ||
          !_same(Uint8List.sublistView(header, 0, _magic.length), _magic)) {
        throw const CryptoMismatch();
      }
      final fileKey = _derive(
        key,
        Uint8List.sublistView(header, _magic.length),
        'file',
      );
      var sealed = await _fill(from, _sealedChunk);
      for (var number = 0; ; number++) {
        final next = await _fill(from, _sealedChunk);
        final last = next.isEmpty;
        yield crypto.open(fileKey, _nonce(number, last), sealed);
        if (last) break;
        sealed = next;
      }
    } finally {
      await from.close();
    }
  }

  /// Exactly [count] bytes, fewer only at the end of the file.
  static Future<Uint8List> _fill(RandomAccessFile file, int count) async {
    final bytes = Uint8List(count);
    var at = 0;
    while (at < count) {
      final read = await file.readInto(bytes, at);
      if (read == 0) break;
      at += read;
    }
    return at == count ? bytes : Uint8List.sublistView(bytes, 0, at);
  }

  /// HKDF-SHA256 with one block: a key of its own for each salt and use.
  static Uint8List _derive(Uint8List key, Uint8List salt, String use) {
    final extracted = Hmac(sha256, salt).convert(key).bytes;
    return Uint8List.fromList(
      Hmac(sha256, extracted).convert([...ascii.encode(use), 1]).bytes,
    );
  }

  static Uint8List _nonce(int number, bool last) {
    final nonce = Uint8List(LibCrypto.nonceBytes);
    ByteData.sublistView(nonce).setUint64(0, number);
    nonce[8] = last ? 1 : 0;
    return nonce;
  }

  static bool _same(Uint8List a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
