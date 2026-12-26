import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../audio/data/json_file.dart';
import '../device_library/device_library.dart';
import '../files/file_operations.dart';
import 'bin_files.dart';
import 'bin_item.dart';

/// A workspace that keeps something about files: playlists, reading places,
/// bookmarks. The bin tells every follower about every file, whichever screen
/// it was deleted from; one that knows nothing about the file does nothing.
class BinFollower {
  const BinFollower({
    this.onLeft,
    this.onForgotten,
    this.onRestored,
    this.onMoved,
  });

  /// The file is no longer at this place. What is known about it is kept: it
  /// may come back.
  final Future<void> Function(Uri original)? onLeft;

  /// The file was removed for good, so what is known about it can go.
  final Future<void> Function(Uri original)? onForgotten;

  /// The file is back, at [restored]. That differs from [original] when the
  /// old name was taken.
  final Future<void> Function(Uri original, Uri restored)? onRestored;

  /// PORTA renamed the file or moved it to another folder. It never left, so
  /// what is playing or open carries on.
  final Future<void> Function(Uri from, Uri to)? onMoved;
}

/// PORTA's one bin, shared by every kind of file.
///
/// Deleted files wait in a hidden folder on their own storage ([BinFiles])
/// for [BinItem.keepDays] days. This class keeps the list of them.
class Bin extends ChangeNotifier {
  Bin({this._data});

  factory Bin.persistent() => Bin(
    data: JsonFile(() async {
      final support = await getApplicationSupportDirectory();
      return File.fromUri(support.uri.resolve('porta-bin-v1.json'));
    }, maxBytes: 16 << 20),
  );

  static const maxItems = 2000;

  final JsonFile? _data;
  final _followers = <BinFollower>[];
  var _items = <BinItem>[];
  bool _loadFailed = false;
  bool _disposed = false;
  Future<void> _pending = Future.value();

  /// Android's file index, told about files that leave and come back.
  DeviceLibrary? device;

  /// What is in the bin, newest first.
  List<BinItem> get items => List.unmodifiable(_items.reversed);

  bool isBinned(Uri original) =>
      _items.any((item) => item.original == original);

  /// Set by Haven: whether PORTA keeps the file from [original] there.
  bool Function(Uri original)? isElsewhere;

  /// Whether the file from [original] waits here or in Haven, so lists leave
  /// out what is known about it.
  bool isAway(Uri original) =>
      isBinned(original) || (isElsewhere?.call(original) ?? false);

  void follow(BinFollower follower) => _followers.add(follower);
  void unfollow(BinFollower follower) => _followers.remove(follower);

  Future<void> load() async {
    try {
      final data = await _data?.read() ?? const {};
      _items = [
        if (data['items'] case final List values)
          for (final value in values) ?BinItem.decode(value),
      ];
      _loadFailed = false;
      _notify();
    } on Exception {
      // The list on disk may still be good, so it is never written over until
      // it can be read. Files wait in the bin folder meanwhile.
      _loadFailed = true;
    }
  }

  /// Takes over songs binned by versions that had a bin in Audio only.
  Future<void> adopt(Iterable<BinItem> older) => _queued(() async {
    final known = {for (final item in _items) item.stored};
    final added = [
      for (final item in older)
        if (!known.contains(item.stored) && !await _isStale(item)) item,
    ];
    if (added.isEmpty) return;
    await _change(
      (items) => items
        ..addAll(added)
        ..sort((a, b) => a.deletedAt.compareTo(b.deletedAt)),
    );
  });

  /// Moves the file at [reference] into the bin. Throws a
  /// [FileOperationException] or [BinFailure] and leaves the file alone when
  /// it cannot.
  Future<BinItem> moveIn(
    Uri reference, {
    int? bytes,
    String? title,
    String? artist,
    DateTime? now,
  }) async {
    if (!FileOperations.canModify(reference)) {
      throw const FileOperationException(FileOperationFailure.unsupported);
    }
    final item = await _queued(() async {
      if (_items.length >= maxItems) throw const BinFailure.full();
      final item = BinFiles.plan(
        reference,
        at: now ?? DateTime.now(),
        bytes: bytes,
        title: title,
        artist: artist,
      );
      // Recorded before it is moved: if PORTA is stopped in between, the file
      // is never hidden without an entry that leads back to it.
      await _change((items) => items.add(item));
      try {
        await BinFiles.moveIn(item);
      } on Exception {
        await _drop([item]);
        rethrow;
      }
      return item;
    });
    await announceLeft(reference);
    return item;
  }

  /// Puts [item] back and returns where it landed.
  Future<Uri> restore(BinItem item) async {
    final restored = await _queued(() async {
      final restored = await BinFiles.restore(item);
      await _drop([item]);
      return restored;
    });
    await announceReturned(item.original, restored);
    return restored;
  }

  /// Removes [items] from the device. Files that could not be removed stay in
  /// the bin; so do files on storage that is not connected, unless
  /// [dropUnreachable] asks to forget their entries.
  Future<BinRemoval> removeForGood(
    Iterable<BinItem> items, {
    bool dropUnreachable = false,
  }) async {
    final removed = <BinItem>[];
    var unreachable = 0;
    String? problem;
    final gone = await _queued(() async {
      for (final item in items.toList()) {
        try {
          if (!await BinFiles.reachable(item)) {
            unreachable++;
            if (!dropUnreachable) continue;
          } else {
            await BinFiles.deleteForever(item.stored);
          }
          removed.add(item);
        } on FileOperationException catch (error) {
          problem = error.message;
        }
      }
      await _drop(removed);
      return [
        for (final item in removed)
          // A newer file may have taken the old place. What is known about
          // that place is then about the newer file.
          if (!await File.fromUri(item.original).exists()) item.original,
      ];
    });
    for (final original in gone) {
      await announceForgotten(original);
    }
    return BinRemoval(
      removed: removed.length,
      unreachable: unreachable,
      problem: problem,
    );
  }

  /// Removes the file at [reference] from the device without the bin. A file
  /// that is already gone is tidied out of every list the same way.
  Future<void> deleteForGood(Uri reference) async {
    await BinFiles.deleteForever(reference);
    await announceLeft(reference);
    // A list may still show a file that already waits in the bin or in Haven.
    // What PORTA knows about it is kept for when it comes back.
    if (!isAway(reference)) await announceForgotten(reference);
  }

  // What followers hear. Haven uses these too, for files it takes and returns.

  Future<void> announceLeft(Uri original) async {
    await _forgetIndexed(original);
    await _tell((follower) => follower.onLeft?.call(original));
  }

  Future<void> announceReturned(Uri original, Uri restored) async {
    await findChanged();
    await _tell((follower) => follower.onRestored?.call(original, restored));
  }

  Future<void> announceForgotten(Uri original) =>
      _tell((follower) => follower.onForgotten?.call(original));

  /// PORTA renamed or moved a file, whichever screen did it: everything kept
  /// about it (playlists, positions, bookmarks, notes) follows it to [to].
  /// False when some of that could not be saved. Call [findChanged] after the
  /// last file, so Android's index finds the new places.
  Future<bool> announceMoved(Uri from, Uri to) async {
    if (from == to) return true;
    await _forgetIndexed(from);
    return _tell((follower) => follower.onMoved?.call(from, to));
  }

  /// Asks Android's index to look for files PORTA copied, renamed or moved.
  Future<void> findChanged() async {
    try {
      await device?.refresh();
    } on Exception {
      // The next scan finds them.
    }
  }

  /// Removes files that have waited longer than the keep time, and entries
  /// whose file is already back in its place. Returns how many files went.
  Future<int> purgeExpired({DateTime? now}) async {
    final cutoff = now ?? DateTime.now();
    await _queued(() async {
      final stale = [
        for (final item in _items)
          if (await _isStale(item)) item,
      ];
      if (stale.isNotEmpty) await _drop(stale);
    });
    final old = [
      for (final item in _items)
        if (!item.expires.isAfter(cutoff)) item,
    ];
    if (old.isEmpty) return 0;
    return (await removeForGood(old)).removed;
  }

  /// An entry left behind when PORTA was stopped halfway: nothing is stored,
  /// and the file is in its own place.
  static Future<bool> _isStale(BinItem item) async =>
      !await File.fromUri(item.stored).exists() &&
      await File.fromUri(item.original).exists();

  /// Takes entries off the list after their files were dealt with. A list
  /// that cannot be saved now is put right by [purgeExpired] later.
  Future<void> _drop(List<BinItem> gone) async {
    if (gone.isEmpty) return;
    final stored = {for (final item in gone) item.stored};
    void remove(List<BinItem> items) =>
        items.removeWhere((item) => stored.contains(item.stored));
    try {
      await _change(remove);
    } on BinFailure {
      remove(_items);
      _notify();
    }
  }

  /// Saves the changed list first, so the screen never shows an unsaved one.
  Future<void> _change(void Function(List<BinItem> items) edit) async {
    if (_loadFailed) await load();
    if (_loadFailed) throw const BinFailure.storage();
    final next = [..._items];
    edit(next);
    try {
      await _data?.write({
        'items': [for (final item in next) item.toJson()],
      });
    } on Exception {
      throw const BinFailure.storage();
    }
    _items = next;
    _notify();
  }

  /// One change at a time, so a restore and a clean-up never share a file.
  Future<T> _queued<T>(Future<T> Function() operation) {
    final result = _pending.then((_) => operation());
    _pending = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  /// Whether every follower managed. One that fails never stops the others.
  Future<bool> _tell(Future<void>? Function(BinFollower) call) async {
    var all = true;
    for (final follower in [..._followers]) {
      try {
        await call(follower);
      } on Exception {
        // A leftover note about a file is harmless; the file itself is done.
        all = false;
      }
    }
    return all;
  }

  Future<void> _forgetIndexed(Uri reference) async {
    try {
      await device?.forget([reference.toFilePath()]);
    } on Exception {
      // The next scan corrects the index.
    }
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

/// What [Bin.removeForGood] did.
class BinRemoval {
  const BinRemoval({
    required this.removed,
    required this.unreachable,
    this.problem,
  });

  final int removed;

  /// Files whose storage is not connected.
  final int unreachable;

  /// Why the last file that failed could not be removed.
  final String? problem;
}

class BinFailure implements Exception {
  const BinFailure.full()
    : message =
          'The bin is full. Empty it, or remove some files from it first.';
  const BinFailure.storage()
    : message =
          'PORTA couldn’t save its list of deleted files, so the file was left '
          'where it was.';

  final String message;
}
