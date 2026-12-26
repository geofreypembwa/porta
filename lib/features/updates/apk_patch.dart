/// PORTA's update patch: what turns the installed APK into the next one, so
/// an update downloads only what changed.
///
/// The file is the text `PORTAP01` followed by one gzip stream:
///
/// - old size (u64), old SHA-256 (32 bytes), new size (u64), new SHA-256;
/// - then records until the new file is complete: old offset (u64), add
///   length (u32), copy length (u32), the add bytes (new minus old, so mostly
///   zeros) and the copy bytes (bytes only the new file has).
///
/// Numbers are little-endian. `tool/update_patch_builder.dart` writes it.
/// This file must stay free of Flutter, because that tool imports it.
library;

import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

const patchMagic = 'PORTAP01';

/// No PORTA build is anywhere near this; a patch that claims more is wrong.
const maxPatchedBytes = 400 << 20;

class PatchFailure implements Exception {
  const PatchFailure(this.reason);

  final String reason;

  @override
  String toString() => 'PatchFailure($reason)';
}

Future<String> fileSha256(File file) async =>
    '${await sha256.bind(file.openRead()).first}';

/// Writes [out] from [old] and [patch]. [newSha256] comes from the release,
/// not from the patch: unless the result matches it exactly, [out] is deleted
/// and a [PatchFailure] is thrown. [old] is only read.
Future<void> applyPatch({
  required File old,
  required File patch,
  required File out,
  required String newSha256,
}) async {
  RandomAccessFile? source;
  RandomAccessFile? target;
  _Reader? reader;
  var done = false;
  try {
    final head = await patch
        .openRead(0, patchMagic.length)
        .expand((chunk) => chunk)
        .toList();
    if (String.fromCharCodes(head) != patchMagic) {
      throw const PatchFailure('This is not a PORTA patch.');
    }
    reader = _Reader(patch.openRead(patchMagic.length).transform(gzip.decoder));
    final oldSize = await reader.u64();
    final oldHash = _hex(await reader.exact(32));
    final newSize = await reader.u64();
    await reader.exact(32);
    if (newSize <= 0 || newSize > maxPatchedBytes) {
      throw const PatchFailure('The new size is not believable.');
    }
    if (await old.length() != oldSize || await fileSha256(old) != oldHash) {
      throw const PatchFailure('The patch is for a different build.');
    }
    source = await old.open();
    target = await out.open(mode: FileMode.write);
    final scratch = Uint8List(64 << 10);
    var written = 0;
    while (written < newSize) {
      final offset = await reader.u64();
      var add = await reader.u32();
      var copy = await reader.u32();
      if (add + copy == 0 ||
          written + add + copy > newSize ||
          offset < 0 ||
          offset > oldSize ||
          add > oldSize - offset) {
        throw const PatchFailure('A record points outside the files.');
      }
      written += add + copy;
      await source.setPosition(offset);
      while (add > 0) {
        final part = await reader.some(min(add, scratch.length));
        if (await source.readInto(scratch, 0, part.length) != part.length) {
          throw const PatchFailure('The installed app could not be read.');
        }
        for (var i = 0; i < part.length; i++) {
          part[i] = (part[i] + scratch[i]) & 0xff;
        }
        await target.writeFrom(part);
        add -= part.length;
      }
      while (copy > 0) {
        final part = await reader.some(min(copy, scratch.length));
        await target.writeFrom(part);
        copy -= part.length;
      }
    }
    await target.close();
    target = null;
    if (await fileSha256(out) != newSha256.toLowerCase()) {
      throw const PatchFailure('The result does not match the release.');
    }
    done = true;
  } on FormatException {
    throw const PatchFailure('The patch is damaged.');
  } finally {
    await reader?.close();
    await source?.close();
    await target?.close();
    if (!done && await out.exists()) await out.delete();
  }
}

String _hex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

/// Reads exact amounts from a stream of chunks.
class _Reader {
  _Reader(Stream<List<int>> stream) : _chunks = StreamIterator(stream);

  final StreamIterator<List<int>> _chunks;
  List<int> _chunk = const [];
  int _at = 0;

  /// A fresh copy of between one and [most] bytes.
  Future<Uint8List> some(int most) async {
    while (_at >= _chunk.length) {
      if (!await _chunks.moveNext()) {
        throw const PatchFailure('The patch ends early.');
      }
      _chunk = _chunks.current;
      _at = 0;
    }
    final count = min(most, _chunk.length - _at);
    final part = Uint8List(count)..setRange(0, count, _chunk, _at);
    _at += count;
    return part;
  }

  Future<Uint8List> exact(int count) async {
    final all = Uint8List(count);
    var filled = 0;
    while (filled < count) {
      final part = await some(count - filled);
      all.setRange(filled, filled += part.length, part);
    }
    return all;
  }

  Future<int> u32() async =>
      (await exact(4)).buffer.asByteData().getUint32(0, Endian.little);

  Future<int> u64() async =>
      (await exact(8)).buffer.asByteData().getUint64(0, Endian.little);

  Future<void> close() => _chunks.cancel();
}
