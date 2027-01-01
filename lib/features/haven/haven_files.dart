import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../bin/bin.dart';
import '../files/file_access.dart';
import '../files/file_operations.dart';
import 'haven_item.dart';

/// What Haven asks of the phone besides its keys.
class HavenPhoneStorage {
  const HavenPhoneStorage();

  static const _channel = MethodChannel('porta/haven');

  /// Where a file can go when its old folder is gone.
  Future<String?> downloads() async => '/storage/emulated/0/Download';

  /// Free space where Haven keeps its files, or null when it is not known.
  Future<int?> freeBytes() async {
    try {
      return await _channel.invokeMethod<int>('freeBytes');
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// Removes the small pictures kept of images and videos. They are made
  /// again when they are shown.
  Future<void> forgetThumbnails() async {
    try {
      await _channel.invokeMethod<void>('forgetThumbnails');
    } on PlatformException {
      // They stay in PORTA's own storage until the cache is full.
    } on MissingPluginException {
      // None are kept.
    }
  }

  /// Tells Android's media list, which the gallery reads, that files at
  /// [paths] came or went.
  Future<void> mediaChanged(List<String> paths) async {
    try {
      await _channel.invokeMethod<void>('mediaChanged', {'paths': paths});
    } on PlatformException {
      // Android notices by itself later.
    } on MissingPluginException {
      // Nothing to tell.
    }
  }
}

/// A move that did not happen, in words for the person. The file is still
/// where it was.
class HavenMoveFailure implements Exception {
  const HavenMoveFailure(this.message, {this.folderGone = false});

  final String message;

  /// The old folder cannot be used, so another place may still work.
  final bool folderGone;
}

/// Lets the person stop a copy.
class HavenCancel {
  bool _cancelled = false;
  bool get cancelled => _cancelled;
  void cancel() => _cancelled = true;
}

class HavenCancelled implements Exception {
  const HavenCancelled();
}

/// How Haven keeps a file's bytes and its record. Android keeps other apps out
/// of PORTA's storage, so the bytes stay as they are ([PlainVault]). A computer
/// has no such storage, so there they are encrypted.
abstract class HavenVault {
  const HavenVault();

  /// Whether records can be read and files moved now.
  bool get open => true;

  /// Writes the file [source] into Haven as [data], and reads both again to
  /// see that every byte is there.
  Future<void> store(
    File source,
    File data,
    int size,
    void Function(double done)? onProgress,
    HavenCancel? cancel,
  );

  /// Writes the file kept as [data] back out as [target], checked the same way.
  Future<void> fetch(
    File data,
    File target,
    int size,
    void Function(double done)? onProgress,
    HavenCancel? cancel,
  );

  /// The size of the file kept as [data].
  Future<int> length(File data) async => (await data.stat()).size;

  String writeRecord(HavenItem item) => jsonEncode(item.toJson());

  HavenItem readRecord(String id, String text) {
    final map = jsonDecode(text);
    if (map is Map<String, dynamic>) return HavenItem.decode(id, map);
    throw const FormatException('Damaged Haven record');
  }

  /// A mark that says a file came from [original] without saying what
  /// [original] is. Null when records can always be read.
  String? mark(Uri original) => null;

  /// The mark in a record, read without opening it.
  String? markIn(String text) => null;

  /// A file the viewers can read, made in [folder] if the kept one is not it.
  Future<File> view(HavenItem item, File data, Directory folder) async => data;

  /// Removes what [view] made in [folder].
  Future<void> closeViews(Directory folder) async {}
}

/// Files kept as they are.
class PlainVault extends HavenVault {
  const PlainVault();

  @override
  Future<void> store(
    File source,
    File data,
    int size,
    void Function(double done)? onProgress,
    HavenCancel? cancel,
  ) => HavenFiles._copy(source, data, size, onProgress, cancel);

  @override
  Future<void> fetch(
    File data,
    File target,
    int size,
    void Function(double done)? onProgress,
    HavenCancel? cancel,
  ) => HavenFiles._copy(data, target, size, onProgress, cancel);
}

/// Haven's files, in PORTA's own storage where other apps cannot look.
///
/// Each file is two files with one random name: the bytes (`.data`) and a
/// small record (`.json`). A file is copied, compared with the original byte
/// by byte and recorded before the original is deleted, in both directions.
/// Being stopped halfway can leave a second copy, never none.
class HavenFiles extends ChangeNotifier {
  HavenFiles({
    required this.bin,
    Future<Directory> Function()? folder,
    this.phone = const HavenPhoneStorage(),
    this.vault = const PlainVault(),
    Random? random,
  }) : _folder = folder ?? _supportFolder,
       _random = random ?? Random.secure() {
    bin.isElsewhere = _isAway;
  }

  bool _isAway(Uri original) {
    if (_away.contains(original)) return true;
    final mark = vault.mark(original);
    return mark != null && _marks.contains(mark);
  }

  static Future<Directory> _supportFolder() async => Directory.fromUri(
    (await getApplicationSupportDirectory()).uri.resolve('haven/'),
  );

  /// Kept free, so a move never fills the phone to the last byte.
  static const spareBytes = 64 << 20;
  static const _chunk = 1 << 20;

  /// Its followers keep what PORTA knows about a file while it is away.
  final Bin bin;
  final HavenPhoneStorage phone;
  final HavenVault vault;
  final Future<Directory> Function() _folder;
  final Random _random;

  var _items = <HavenItem>[];
  final _away = <Uri>{};
  final _marks = <String>{};
  Future<void> _pending = Future.value();
  bool _loaded = false;
  bool _disposed = false;

  /// What is in Haven, newest first. Shown only while Haven is open.
  List<HavenItem> get items => List.unmodifiable(_items);
  bool get loaded => _loaded;

  /// Reads the records, and finishes or undoes moves that were cut short.
  Future<void> load() => _queued(() async {
    final folder = await _folder();
    final found = <HavenItem>[];
    _marks.clear();
    if (await folder.exists()) {
      final names = {
        await for (final entry in folder.list(followLinks: false))
          if (entry is File) entry.uri.pathSegments.last,
      };
      for (final name in names) {
        final dot = name.lastIndexOf('.');
        if (dot != _idLength) continue;
        final id = name.substring(0, dot);
        switch (name.substring(dot)) {
          case '.part':
            // An unfinished copy: the original was not touched yet.
            await _tidy(_file(folder, id, 'part'));
          case '.json' when !names.contains('$id.data'):
            await _tidy(_file(folder, id, 'json'));
          case '.data':
            // Records that cannot be read yet are read when Haven opens.
            if (vault.open) {
              found.add(await _read(folder, id));
            } else if (await _markIn(folder, id) case final mark?) {
              _marks.add(mark);
            }
        }
      }
    }
    found.sort((a, b) => b.addedAt.compareTo(a.addedAt));
    _items = found;
    _away.clear();
    for (final item in found) {
      final original = item.original;
      if (original != null) {
        // Left by a move out that was cut short.
        await _tidy(_outgoing(File.fromUri(original).parent.path, item));
      }
      // A copy cut short leaves the original in place: it is not away.
      if (original != null && !await File.fromUri(original).exists()) {
        _away.add(original);
      }
    }
    _loaded = vault.open;
    _notify();
  });

  Future<String?> _markIn(Directory folder, String id) async {
    try {
      return vault.markIn(await _file(folder, id, 'json').readAsString());
    } on Exception {
      return null;
    }
  }

  /// Forgets the names read from Haven and removes what viewers were given.
  /// Called when it locks; only a [vault] that encrypts needs it.
  Future<void> close() {
    if (vault.open) return Future.value();
    return _queued(() async {
      for (final item in _items) {
        final original = item.original;
        final mark = original == null ? null : vault.mark(original);
        if (mark != null && _away.contains(original)) _marks.add(mark);
      }
      _items = [];
      _away.clear();
      _loaded = false;
      await vault.closeViews(await _views());
      _notify();
    });
  }

  Future<Directory> _views() async =>
      Directory.fromUri((await _folder()).uri.resolve('open/'));

  /// Removes what viewers were given, also what a crash left behind.
  Future<void> closeViews() =>
      _queued(() async => vault.closeViews(await _views()));

  Future<HavenItem> _read(Directory folder, String id) async {
    final data = _file(folder, id, 'data');
    try {
      return vault.readRecord(
        id,
        await _file(folder, id, 'json').readAsString(),
      );
    } on Exception {
      // The bytes are what matters: list them without their record.
    }
    final stat = await data.stat();
    return HavenItem(
      id: id,
      name: 'Recovered file ${id.substring(0, 6)}',
      addedAt: stat.modified,
      bytes: await vault.length(data),
    );
  }

  /// Moves the file at [reference] into Haven. [onProgress] goes from 0 to 1.
  Future<HavenItem> moveIn(
    Uri reference, {
    void Function(double done)? onProgress,
    HavenCancel? cancel,
    DateTime? now,
  }) async {
    if (!FileOperations.canModify(reference)) {
      throw HavenMoveFailure(FileOperationFailure.unsupported.message);
    }
    final item = await _queued(() async {
      final source = File.fromUri(reference);
      final before = await _stat(source);
      final free = await phone.freeBytes();
      if (free != null && free < before.size + spareBytes) {
        throw const HavenMoveFailure(
          'There is not enough free space to move this file. Moving needs '
          'room for a second copy for a moment.',
        );
      }
      final folder = await _folder();
      await _guard(() => folder.create(recursive: true));
      final item = HavenItem(
        id: _newId(),
        name: reference.pathSegments.last,
        original: reference,
        addedAt: now ?? DateTime.now(),
        bytes: before.size,
        modified: before.modified,
      );
      final part = _file(folder, item.id, 'part');
      final data = _file(folder, item.id, 'data');
      final record = _file(folder, item.id, 'json');
      try {
        await vault.store(source, part, before.size, onProgress, cancel);
        final after = await _stat(source);
        if (after.size != before.size || after.modified != before.modified) {
          throw const HavenMoveFailure(
            'This file changed while it was being moved. Try again.',
          );
        }
        await _guard(() async {
          await record.writeAsString(vault.writeRecord(item), flush: true);
          await part.rename(data.path);
        });
        await _guard(source.delete, denied: true);
      } on Exception {
        await _tidy(part);
        // The original is still there, so the copy can go.
        if (await source.exists()) {
          await _tidy(data);
          await _tidy(record);
        }
        rethrow;
      }
      _items = [item, ..._items];
      _away.add(reference);
      _notify();
      return item;
    });
    await phone.forgetThumbnails();
    await phone.mediaChanged([reference.toFilePath()]);
    await bin.announceLeft(reference);
    return item;
  }

  /// Moves [item] back to its old folder, or into [folder], and returns where
  /// it landed. A taken name becomes "name (restored)".
  Future<Uri> moveOut(
    HavenItem item, {
    String? folder,
    void Function(double done)? onProgress,
    HavenCancel? cancel,
  }) async {
    final landed = await _queued(() async {
      final home = await _folder();
      final data = _file(home, item.id, 'data');
      await _stat(data);
      final size = await vault.length(data);
      final original = item.original;
      final target =
          folder ??
          (original == null ? null : File.fromUri(original).parent.path);
      if (target == null) {
        throw const HavenMoveFailure(
          'PORTA no longer knows where this file came from.',
          folderGone: true,
        );
      }
      final free = await phone.freeBytes();
      if (free != null && free < size + spareBytes) {
        throw const HavenMoveFailure(
          'There is not enough free space to move this file out. Moving needs '
          'room for a second copy for a moment.',
        );
      }
      try {
        await Directory(target).create(recursive: true);
      } on FileSystemException {
        throw const HavenMoveFailure(
          'The folder this file came from cannot be used now. Its storage may '
          'not be connected.',
          folderGone: true,
        );
      }
      final place = await _reserve(target, item.name);
      final part = _outgoing(target, item);
      try {
        await vault.fetch(data, part, size, onProgress, cancel);
        await _guard(() async {
          if (item.modified case final modified?) {
            try {
              await part.setLastModified(modified);
            } on FileSystemException {
              // Some storage does not keep times.
            }
          }
          // Over the empty file that holds the name.
          await part.rename(place.path);
        });
      } on Exception {
        await _tidy(part);
        await _tidy(place);
        rethrow;
      }
      await _drop(home, item);
      return place.uri;
    });
    await phone.mediaChanged([landed.toFilePath()]);
    await bin.announceReturned(item.original ?? landed, landed);
    return landed;
  }

  /// Removes [item] from the phone. This cannot be undone.
  Future<void> deleteForGood(HavenItem item) async {
    await _queued(() async {
      final home = await _folder();
      await _guard(() async {
        final data = _file(home, item.id, 'data');
        if (await data.exists()) await data.delete();
      });
      await _drop(home, item);
    });
    final original = item.original;
    if (original != null && !await File.fromUri(original).exists()) {
      await bin.announceForgotten(original);
    }
  }

  /// Gives [item] a new name, which it also has when it moves out.
  Future<void> rename(HavenItem item, String name) => _queued(() async {
    final problem = FileOperations.checkName(name);
    if (problem != null) throw HavenMoveFailure(problem.message);
    final next = item.renamed(name.trim());
    final home = await _folder();
    await _guard(() async {
      final part = _file(home, item.id, 'part');
      await part.writeAsString(vault.writeRecord(next), flush: true);
      await part.rename(_file(home, item.id, 'json').path);
    });
    _items = [for (final one in _items) one.id == item.id ? next : one];
    _notify();
  });

  /// [item] for the viewers: with no address, so nothing about it is saved,
  /// and marked private for the players.
  Future<SelectedFile> open(HavenItem item) => _queued(() async {
    final data = _file(await _folder(), item.id, 'data');
    return SelectedFile(
      details: item.details,
      access: LocalFileAccess(
        (await vault.view(item, data, await _views())).path,
      ),
      private: true,
    );
  });

  // Helpers ------------------------------------------------------------------

  static const _idLength = 32;

  String _newId() => [
    for (var i = 0; i < _idLength ~/ 2; i++)
      _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ].join();

  static File _file(Directory folder, String id, String kind) =>
      File.fromUri(folder.uri.resolve('$id.$kind'));

  /// The unfinished copy of [item] on its way out to [folder].
  static File _outgoing(String folder, HavenItem item) =>
      File('$folder/.${item.id}.porta-part');

  Future<void> _drop(Directory home, HavenItem item) async {
    await _tidy(_file(home, item.id, 'data'));
    await _tidy(_file(home, item.id, 'json'));
    _items = [
      for (final one in _items)
        if (one.id != item.id) one,
    ];
    final original = item.original;
    _away.remove(original);
    if (original != null) {
      final mark = vault.mark(original);
      if (mark != null) _marks.remove(mark);
    }
    _notify();
  }

  static Future<FileStat> _stat(File file) async {
    final stat = await file.stat();
    if (stat.type == FileSystemEntityType.notFound) {
      throw HavenMoveFailure(FileOperationFailure.missing.message);
    }
    if (stat.type != FileSystemEntityType.file) {
      throw HavenMoveFailure(FileOperationFailure.failed.message);
    }
    return stat;
  }

  /// Copies [source] into the new file [target], then reads both again and
  /// compares every byte.
  static Future<void> _copy(
    File source,
    File target,
    int size,
    void Function(double done)? onProgress,
    HavenCancel? cancel,
  ) => _guard(() async {
    final total = max(1, size * 2);
    var done = 0;
    void step(int bytes) {
      if (cancel?.cancelled ?? false) throw const HavenCancelled();
      done += bytes;
      onProgress?.call(min(1, done / total));
    }

    final from = await source.open();
    try {
      final to = await target.open(mode: FileMode.writeOnly);
      try {
        while (true) {
          final bytes = await from.read(_chunk);
          if (bytes.isEmpty) break;
          await to.writeFrom(bytes);
          step(bytes.length);
        }
        await to.flush();
      } finally {
        await to.close();
      }
      await from.setPosition(0);
      final copy = await target.open();
      try {
        while (true) {
          final a = await from.read(_chunk);
          final b = await copy.read(_chunk);
          if (!_same(a, b)) {
            throw const HavenMoveFailure(
              'The copy did not match the file, so nothing was moved. Try '
              'again.',
            );
          }
          if (a.isEmpty) break;
          step(a.length);
        }
      } finally {
        await copy.close();
      }
    } finally {
      await from.close();
    }
  });

  static bool _same(Uint8List a, Uint8List b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// Creates an empty file under a free name, so nothing is written over.
  static Future<File> _reserve(String folder, String name) async {
    final dot = name.lastIndexOf('.');
    final stem = dot > 0 ? name.substring(0, dot) : name;
    final extension = dot > 0 ? name.substring(dot) : '';
    for (var n = 0; n <= 99; n++) {
      final suffix = switch (n) {
        0 => '',
        1 => ' (restored)',
        _ => ' (restored $n)',
      };
      final place = File('$folder/$stem$suffix$extension');
      try {
        return await place.create(exclusive: true);
      } on FileSystemException {
        if (await FileSystemEntity.type(place.path, followLinks: false) ==
            FileSystemEntityType.notFound) {
          throw const HavenMoveFailure(
            'Android did not allow a file in the folder this one came from.',
            folderGone: true,
          );
        }
      }
    }
    throw HavenMoveFailure(FileOperationFailure.exists.message);
  }

  static Future<T> _guard<T>(
    Future<T> Function() work, {
    bool denied = false,
  }) async {
    try {
      return await work();
    } on FileSystemException {
      throw HavenMoveFailure(
        denied
            ? 'Android did not let PORTA remove the original, so the file was '
                  'left where it was.'
            : 'PORTA could not finish the move. The file was left where it '
                  'was.',
      );
    }
  }

  static Future<void> _tidy(File file) async {
    try {
      await file.delete();
    } on FileSystemException {
      // Already gone, or cleaned up at the next start.
    }
  }

  /// One change at a time.
  Future<T> _queued<T>(Future<T> Function() work) {
    final next = _pending.then((_) => work());
    _pending = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
