import 'dart:io';
import 'dart:typed_data';

/// Whether two files hold exactly the same bytes. False when [stop] asks to
/// give up, so a half-compared file is never called a copy.
Future<bool> sameContents(File a, File b, {bool Function()? stop}) async {
  final length = await a.length();
  if (await b.length() != length) return false;
  final left = await a.open();
  try {
    final right = await b.open();
    try {
      var read = 0;
      while (read < length) {
        if (stop?.call() ?? false) return false;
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

/// Sets of [items] whose files are byte for byte the same, the sets that waste
/// the most space first. The caller orders each set. Nothing is changed.
Future<List<List<T>>> findSameFiles<T>(
  Iterable<T> items, {
  required int? Function(T item) size,
  required Uri Function(T item) reference,
  bool Function()? stop,
  void Function(int done, int total)? onProgress,
}) async {
  final bySize = <int, List<T>>{};
  for (final item in items) {
    final bytes = size(item);
    if (reference(item).isScheme('file') && bytes != null && bytes > 0) {
      bySize.putIfAbsent(bytes, () => []).add(item);
    }
  }
  bySize.removeWhere((_, candidates) => candidates.length < 2);
  final found = <List<T>>[];
  var done = 0;
  for (final candidates in bySize.values) {
    onProgress?.call(done++, bySize.length);
    // One file under two names is not two copies: deleting "the other" would
    // delete the only one. So links are followed first.
    final files = <String, T>{};
    for (final item in candidates) {
      try {
        final path = await File.fromUri(reference(item)).resolveSymbolicLinks();
        // The name that is the file itself wins over a link to it.
        if (path == reference(item).toFilePath()) {
          files[path] = item;
        } else {
          files.putIfAbsent(path, () => item);
        }
      } on FileSystemException {
        // Gone or unreadable: not offered.
      }
    }
    final sets = <List<(String, T)>>[];
    for (final MapEntry(key: path, value: item) in files.entries) {
      if (stop?.call() ?? false) return const [];
      try {
        var placed = false;
        for (final set in sets) {
          if (await sameContents(File(set.first.$1), File(path), stop: stop)) {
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
  int wasted(List<T> set) => size(set.first)! * (set.length - 1);
  return found..sort((a, b) => wasted(b).compareTo(wasted(a)));
}
