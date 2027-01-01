import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../haven_files.dart';
import '../haven_item.dart';
import 'haven_cipher.dart';
import 'libcrypto.dart';

/// Haven's files on a computer: bytes and records are encrypted with the Haven
/// key, which is there only while Haven is open.
class SealedVault extends HavenVault {
  const SealedVault({required this.cipher, required this.key});

  final HavenCipher cipher;

  /// The Haven key, or null while Haven is locked.
  final Uint8List? Function() key;

  static const _protection = 'aes-256-gcm';

  static const _locked = HavenMoveFailure(
    'Haven locked before that was done. Open it and try again.',
  );
  static const _damaged = HavenMoveFailure(
    'This file in Haven is damaged or was changed, so it cannot be read. '
    'Nothing was removed.',
  );

  @override
  bool get open => key() != null;

  /// A copy, so that locking half way leaves a move able to finish or fail
  /// cleanly rather than write with a wiped key.
  Uint8List _key() {
    final held = key();
    if (held == null) throw _locked;
    return Uint8List.fromList(held);
  }

  @override
  Future<void> store(
    File source,
    File data,
    int size,
    void Function(double done)? onProgress,
    HavenCancel? cancel,
  ) => _work(() async {
    final step = _progress(size, onProgress, cancel);
    final key = _key();
    try {
      await cipher.encryptFile(source, data, key, onBytes: step);
      // Read back from disk, decrypted, against the original.
      await _compare(cipher.decrypt(data, key), source, step);
    } finally {
      _wipe(key);
    }
  });

  @override
  Future<void> fetch(
    File data,
    File target,
    int size,
    void Function(double done)? onProgress,
    HavenCancel? cancel,
  ) => _work(() async {
    final step = _progress(size, onProgress, cancel);
    final key = _key();
    try {
      await _write(data, target, key, step);
      await _compare(cipher.decrypt(data, key), target, step);
    } finally {
      _wipe(key);
    }
  });

  Future<void> _write(
    File data,
    File target,
    Uint8List key,
    void Function(int bytes) step,
  ) async {
    final to = await target.open(mode: FileMode.writeOnly);
    try {
      await for (final piece in cipher.decrypt(data, key)) {
        await to.writeFrom(piece);
        step(piece.length);
      }
      await to.flush();
    } finally {
      await to.close();
    }
  }

  static Future<void> _compare(
    Stream<Uint8List> pieces,
    File file,
    void Function(int bytes) step,
  ) async {
    const different = HavenMoveFailure(
      'The copy did not match the file, so nothing was moved. Try again.',
    );
    final from = await file.open();
    try {
      await for (final piece in pieces) {
        var at = 0;
        while (at < piece.length) {
          final bytes = await from.read(piece.length - at);
          if (bytes.isEmpty) throw different;
          for (var i = 0; i < bytes.length; i++) {
            if (bytes[i] != piece[at + i]) throw different;
          }
          at += bytes.length;
        }
        step(piece.length);
      }
      if ((await from.read(1)).isNotEmpty) throw different;
    } finally {
      await from.close();
    }
  }

  @override
  Future<int> length(File data) async {
    try {
      return HavenCipher.openedLength((await data.stat()).size);
    } on CryptoMismatch {
      return 0;
    }
  }

  @override
  String writeRecord(HavenItem item) {
    final key = _key();
    try {
      final original = item.original;
      return jsonEncode({
        'format': HavenItem.format,
        'protection': _protection,
        if (original != null) 'from': mark(original),
        'sealed': base64.encode(
          cipher.sealBytes(
            key,
            utf8.encode(super.writeRecord(item)),
            use: 'record:${item.id}',
          ),
        ),
      });
    } finally {
      _wipe(key);
    }
  }

  @override
  HavenItem readRecord(String id, String text) {
    final map = jsonDecode(text);
    if (map case {'protection': _protection, 'sealed': final String sealed}) {
      final key = _key();
      try {
        // Bound to the file's own name, so records cannot be swapped.
        return super.readRecord(
          id,
          utf8.decode(
            cipher.openBytes(key, base64.decode(sealed), use: 'record:$id'),
          ),
        );
      } finally {
        _wipe(key);
      }
    }
    throw const FormatException('Damaged Haven record');
  }

  @override
  String mark(Uri original) =>
      sha256.convert(utf8.encode(original.toString())).toString();

  @override
  String? markIn(String text) {
    final map = jsonDecode(text);
    return map is Map && map['from'] is String ? map['from'] as String : null;
  }

  @override
  Future<File> view(HavenItem item, File data, Directory folder) async {
    final key = _key();
    final extension = RegExp(r'\.[A-Za-z0-9]{1,8}$').stringMatch(item.name);
    final random = Random.secure();
    final name = [
      for (var i = 0; i < 16; i++)
        random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ].join();
    final file = File.fromUri(folder.uri.resolve('$name${extension ?? ''}'));
    try {
      await folder.create(recursive: true);
      await _write(data, file, key, (_) {});
      // Locked while it was being made: nothing readable may stay.
      if (!open) throw _locked;
      return file;
    } on Object {
      if (await file.exists()) await file.delete();
      rethrow;
    } finally {
      _wipe(key);
    }
  }

  @override
  Future<void> closeViews(Directory folder) async {
    try {
      if (await folder.exists()) await folder.delete(recursive: true);
    } on FileSystemException {
      // Tried again at the next lock and the next start.
    }
  }

  /// Both passes count: writing, then checking.
  static void Function(int bytes) _progress(
    int size,
    void Function(double done)? onProgress,
    HavenCancel? cancel,
  ) {
    final total = max(1, size * 2);
    var done = 0;
    return (bytes) {
      if (cancel?.cancelled ?? false) throw const HavenCancelled();
      done += bytes;
      onProgress?.call(min(1, done / total));
    };
  }

  static Future<void> _work(Future<void> Function() work) async {
    try {
      await work();
    } on CryptoMismatch {
      throw _damaged;
    } on CryptoUnavailable {
      throw const HavenMoveFailure(
        'PORTA could not use this computer’s encryption, so nothing was moved.',
      );
    } on FileSystemException {
      throw const HavenMoveFailure(
        'PORTA could not finish the move. The file was left where it was.',
      );
    }
  }

  static void _wipe(Uint8List key) => key.fillRange(0, key.length, 0);
}
