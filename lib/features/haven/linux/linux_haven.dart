import 'dart:async';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../../bin/bin.dart';
import '../../video/data/desktop_thumbnails.dart';
import '../haven.dart';
import '../haven_files.dart';
import '../haven_lock.dart';
import 'haven_cipher.dart';
import 'keyring.dart';
import 'libcrypto.dart';
import 'linux_haven_keys.dart';
import 'sealed_vault.dart';

/// Haven on a Linux desktop. Null when the computer has no OpenSSL PORTA can
/// use: then Haven is not offered and nothing is moved or changed.
Future<Haven?> startLinuxHaven({required Bin bin}) async {
  final crypto = LibCrypto.load();
  if (crypto == null) return null;
  final cipher = HavenCipher(crypto);
  final keys = LinuxHavenKeys(cipher: cipher, keyring: Keyring());
  final haven = linuxHaven(
    bin: bin,
    keys: keys,
    lock: HavenLock.persistent(keys: keys),
    storage: const LinuxHavenStorage(),
  );
  await haven.lock.load();
  try {
    // An unlocked copy left by a crash goes first.
    await haven.files.closeViews();
    await haven.files.load();
  } on Exception {
    // Read again when Haven opens. Nothing was changed.
  }
  return haven;
}

/// Puts Haven together: encrypted files, forgotten again when it locks.
Haven linuxHaven({
  required Bin bin,
  required LinuxHavenKeys keys,
  required HavenLock lock,
  required HavenPhoneStorage storage,
  Future<Directory> Function()? folder,
}) {
  final files = HavenFiles(
    bin: bin,
    folder: folder,
    phone: storage,
    vault: SealedVault(
      cipher: keys.cipher,
      key: () => keys.isOpen ? keys.key : null,
    ),
  );
  lock.addListener(() {
    if (!lock.isOpen) unawaited(files.close());
  });
  return Haven(lock: lock, files: files);
}

/// What a computer has to do besides: drop the frames kept of videos, so that
/// none of a file moved into Haven stays behind. They are made again.
class LinuxHavenStorage extends HavenPhoneStorage {
  const LinuxHavenStorage();

  @override
  Future<String?> downloads() async => (await getDownloadsDirectory())?.path;

  @override
  Future<void> forgetThumbnails() async {
    try {
      final cache = await DesktopThumbnails.defaultCacheDirectory();
      await cache.delete(recursive: true);
    } on Exception {
      // Nothing kept, or it goes with the cache.
    }
  }
}
