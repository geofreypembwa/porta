/// A folder in a media-focused folder tree, holding items of type [T].
class MediaFolder<T> {
  MediaFolder(this.path, this.name, this.volume);

  final String path;
  final String name;
  final String? volume;
  final List<MediaFolder<T>> folders = [];
  final List<T> items = [];

  /// Items in this folder and every folder below it.
  int get totalItems =>
      items.length +
      folders.fold<int>(0, (total, folder) => total + folder.totalItems);

  /// Every item in this folder and its subfolders.
  Iterable<T> get descendants sync* {
    yield* items;
    for (final folder in folders) {
      yield* folder.descendants;
    }
  }

  /// This folder and every folder below it that directly holds items, in
  /// tree order. Library Folders tabs list these flat.
  Iterable<MediaFolder<T>> get withItems sync* {
    if (items.isNotEmpty) yield this;
    for (final folder in folders) {
      yield* folder.withItems;
    }
  }

  /// The chain of folders from this one down to [target], or null.
  List<MediaFolder<T>>? find(String target) {
    if (path == target) return [this];
    if (path.isNotEmpty && !target.startsWith(path)) return null;
    for (final folder in folders) {
      final found = folder.find(target);
      if (found != null) return [this, ...found];
    }
    return null;
  }
}

/// Separates a path into its parent folder and name. Handles `/` and `\`.
(String?, String) splitMediaPath(String path) {
  final trimmed = path.length > 1 && (path.endsWith('/') || path.endsWith(r'\'))
      ? path.substring(0, path.length - 1)
      : path;
  final index = trimmed.lastIndexOf(RegExp(r'[/\\]'));
  if (index < 0) return (null, trimmed);
  final parent = index == 0
      ? trimmed.substring(0, 1)
      : trimmed.substring(0, index);
  return (parent, trimmed.substring(index + 1));
}

/// Builds one root per storage volume. Each root is the deepest folder shared
/// by that volume's items, and only folders that contain items, or lead to
/// them, are included.
List<MediaFolder<T>> buildMediaFolders<T>(
  Iterable<T> items, {
  required String? Function(T item) folderOf,
  required String? Function(T item) volumeOf,
  required int Function(T a, T b) compareItems,
}) {
  final byVolume = <String?, List<T>>{};
  for (final item in items) {
    if (folderOf(item) == null) continue;
    byVolume.putIfAbsent(volumeOf(item), () => []).add(item);
  }
  final roots = <MediaFolder<T>>[];
  for (final MapEntry(key: volume, value: members) in byVolume.entries) {
    final rootPath = _common(members.map((item) => folderOf(item)!));
    final (_, rootName) = splitMediaPath(rootPath);
    final root = MediaFolder<T>(
      rootPath,
      volume ?? (rootName.isEmpty ? 'Storage' : rootName),
      volume,
    );
    final nodes = <String, MediaFolder<T>>{rootPath: root};
    MediaFolder<T> node(String path) {
      if (nodes[path] case final existing?) return existing;
      final (parent, name) = splitMediaPath(path);
      final created = MediaFolder<T>(path, name.isEmpty ? path : name, volume);
      nodes[path] = created;
      final owner =
          parent == null || parent == path || !_within(parent, rootPath)
          ? root
          : node(parent);
      owner.folders.add(created);
      return created;
    }

    for (final item in members) {
      node(folderOf(item)!).items.add(item);
    }
    void sort(MediaFolder<T> folder) {
      folder.folders.sort(
        (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
      );
      folder.items.sort(compareItems);
      folder.folders.forEach(sort);
    }

    sort(root);
    roots.add(root);
  }
  return roots
    ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
}

String _common(Iterable<String> folders) {
  String? common;
  for (final folder in folders) {
    if (common == null) {
      common = folder;
      continue;
    }
    while (common != null && !_within(folder, common)) {
      final (parent, _) = splitMediaPath(common);
      common = parent == common ? null : parent;
    }
    if (common == null) return '';
  }
  return common ?? '';
}

bool _within(String path, String folder) {
  if (path == folder) return true;
  if (folder.endsWith('/') || folder.endsWith(r'\')) {
    return path.startsWith(folder);
  }
  return path.startsWith('$folder/') || path.startsWith('$folder\\');
}
