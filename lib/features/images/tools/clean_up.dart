import 'dart:io';
import 'dart:typed_data';

import '../domain/image_item.dart';

/// Whether two files hold exactly the same bytes.
Future<bool> sameContents(File a, File b) async {
  final length = await a.length();
  if (await b.length() != length) return false;
  final left = await a.open();
  try {
    final right = await b.open();
    try {
      var read = 0;
      while (read < length) {
        final Uint8List x = await left.read(1 << 16);
        final Uint8List y = await right.read(1 << 16);
        if (x.isEmpty || x.length != y.length) return false;
        for (var i = 0; i < x.length; i++) {
          if (x[i] != y[i]) return false;
        }
        read += x.length;
      }
      return true;
    } finally {
      await right.close();
    }
  } finally {
    await left.close();
  }
}

/// Which copy of a set is worth keeping: the camera's, then the oldest, then
/// the one with the shortest path.
int _keepFirst(ImageItem a, ImageItem b) {
  bool camera(ImageItem item) =>
      item.reference.path.toLowerCase().contains('/dcim/');
  if (camera(a) != camera(b)) return camera(a) ? -1 : 1;
  final dates = switch ((a.date, b.date)) {
    (final x?, final y?) => x.compareTo(y),
    (null, null) => 0,
    (null, _) => 1,
    _ => -1,
  };
  if (dates != 0) return dates;
  final length = a.reference.path.length.compareTo(b.reference.path.length);
  return length != 0 ? length : a.reference.path.compareTo(b.reference.path);
}

/// Sets of pictures that are byte for byte the same, the one to keep first and
/// the sets that waste the most space first. Only files PORTA reaches by path
/// are compared, and nothing is changed.
Future<List<List<ImageItem>>> findSameImages(
  Iterable<ImageItem> items, {
  bool Function()? stop,
}) async {
  final bySize = <int, List<ImageItem>>{};
  for (final item in items) {
    final size = item.details.byteLength;
    if (item.hasLocalPath && size != null && size > 0) {
      bySize.putIfAbsent(size, () => []).add(item);
    }
  }
  final found = <List<ImageItem>>[];
  for (final candidates in bySize.values) {
    if (candidates.length < 2) continue;
    // One file under two names is not two copies: deleting "the other" would
    // delete the only one. So links are followed first.
    final files = <String, ImageItem>{};
    for (final item in candidates) {
      try {
        final path = await File.fromUri(item.reference).resolveSymbolicLinks();
        // The name that is the file itself wins over a link to it.
        if (path == item.reference.toFilePath()) {
          files[path] = item;
        } else {
          files.putIfAbsent(path, () => item);
        }
      } on FileSystemException {
        // Gone or unreadable: not offered.
      }
    }
    final sets = <List<(String, ImageItem)>>[];
    for (final MapEntry(key: path, value: item) in files.entries) {
      if (stop?.call() ?? false) return const [];
      try {
        var placed = false;
        for (final set in sets) {
          if (await sameContents(File(set.first.$1), File(path))) {
            set.add((path, item));
            placed = true;
            break;
          }
        }
        if (!placed) sets.add([(path, item)]);
      } on FileSystemException {
        // Gone or unreadable: not offered.
      }
    }
    found.addAll([
      for (final set in sets)
        if (set.length > 1) [for (final (_, item) in set) item],
    ]);
  }
  for (final set in found) {
    set.sort(_keepFirst);
  }
  int wasted(List<ImageItem> set) =>
      set.first.details.byteLength! * (set.length - 1);
  return found..sort((a, b) => wasted(b).compareTo(wasted(a)));
}

/// The [limit] pictures that take the most space.
List<ImageItem> largestImages(Iterable<ImageItem> items, {int limit = 100}) {
  final sized = [
    for (final item in items)
      if ((item.details.byteLength ?? 0) > 0) item,
  ]..sort((a, b) => b.details.byteLength!.compareTo(a.details.byteLength!));
  return sized.take(limit).toList();
}
