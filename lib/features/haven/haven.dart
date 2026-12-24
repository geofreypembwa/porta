import '../bin/bin.dart';
import 'haven_files.dart';
import 'haven_keys.dart';
import 'haven_lock.dart';

/// Haven as the app holds it: the lock, and the files behind it.
class Haven {
  Haven({required this.lock, required this.files});

  static Future<Haven> start({required Bin bin}) async {
    final haven = Haven(
      lock: HavenLock.persistent(keys: const AndroidHavenKeys()),
      files: HavenFiles(bin: bin),
    );
    await haven.lock.load();
    try {
      await haven.files.load();
    } on Exception {
      // Read again when Haven opens. Nothing was changed.
    }
    return haven;
  }

  final HavenLock lock;
  final HavenFiles files;

  void dispose() {
    lock.dispose();
    files.dispose();
  }
}
