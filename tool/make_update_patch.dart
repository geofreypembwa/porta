/// `dart run tool/make_update_patch.dart old.apk new.apk out.patch`
///
/// Writes the patch and applies it once, so a patch that does not rebuild the
/// new APK byte for byte is never published.
library;

import 'dart:io';

import 'package:porta/features/updates/apk_patch.dart';

import 'update_patch_builder.dart';

Future<void> main(List<String> args) async {
  if (args.length != 3) {
    stderr.writeln('usage: make_update_patch.dart old.apk new.apk out.patch');
    exit(64);
  }
  final [oldPath, newPath, outPath] = args;
  final old = File(oldPath);
  final neu = File(newPath);
  final clock = Stopwatch()..start();
  final patch = buildPatch(await old.readAsBytes(), await neu.readAsBytes());
  final out = File(outPath);
  await out.writeAsBytes(patch);

  final check = File('$outPath.check');
  await applyPatch(
    old: old,
    patch: out,
    out: check,
    newSha256: await fileSha256(neu),
  );
  await check.delete();
  stdout.writeln(
    '${out.path}: ${patch.length} bytes for a ${await neu.length()} byte APK '
    '(${clock.elapsed.inSeconds} s, verified)',
  );
}
