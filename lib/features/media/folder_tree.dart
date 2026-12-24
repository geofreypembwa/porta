import '../device_library/device_library.dart'
    show DeviceVolume, StorageVolumeKind;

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

/// Case-insensitive order for names, with the exact text as the tie-break.
int compareMediaText(String a, String b) {
  final folded = a.trim().toLowerCase().compareTo(b.trim().toLowerCase());
  return folded != 0 ? folded : a.compareTo(b);
}

/// One folder that directly contains items, shown in the Folders tab.
class StorageFolder<T> {
  const StorageFolder({
    required this.path,
    required this.name,
    required this.relativePath,
    required this.volume,
    required this.items,
  });

  final String path;
  final String name;

  /// The path below its storage's root ("Music/LoFi"), or just [name] when
  /// the root is not known.
  final String relativePath;
  final String? volume;
  final List<T> items;
}

/// Folders grouped under one physical storage location.
class StorageFolderSection<T> {
  const StorageFolderSection({
    required this.label,
    required this.kind,
    required this.folders,
  });

  final String label;
  final StorageVolumeKind? kind;
  final List<StorageFolder<T>> folders;
}

/// Groups every folder that directly contains items by storage location:
/// Internal storage first, then SD card (when available), then connected
/// drives, then anything whose storage is not known. Audio and Documents both
/// build their Folders tab from this, so the two always list folders the same
/// way. [otherLabel] names the section for items whose storage has no name.
List<StorageFolderSection<T>> groupMediaFoldersByStorage<T>(
  Iterable<T> items, {
  required String? Function(T item) folderOf,
  required String? Function(T item) volumeOf,
  required int Function(T a, T b) compareItems,
  required String otherLabel,
  List<DeviceVolume> volumes = const [],
}) {
  final buckets = <(String?, String), List<T>>{};
  for (final item in items) {
    final folder = folderOf(item);
    if (folder == null || folder.isEmpty) continue;
    buckets.putIfAbsent((volumeOf(item), folder), () => []).add(item);
  }
  if (buckets.isEmpty) return const [];

  DeviceVolume? matchVolume(String folderPath, String? volumeName) {
    DeviceVolume? byPrefix;
    var bestLen = -1;
    for (final volume in volumes) {
      if (volume.id.startsWith('/') &&
          _within(folderPath, volume.id) &&
          volume.id.length > bestLen) {
        byPrefix = volume;
        bestLen = volume.id.length;
      }
      final uriPath = volume.rootUri?.scheme == 'file'
          ? volume.rootUri!.toFilePath()
          : null;
      if (uriPath != null &&
          _within(folderPath, uriPath) &&
          uriPath.length > bestLen) {
        byPrefix = volume;
        bestLen = uriPath.length;
      }
    }
    if (byPrefix != null) return byPrefix;
    if (volumeName == null || volumeName.isEmpty) return null;
    for (final volume in volumes) {
      if (volume.name == volumeName) return volume;
    }
    return null;
  }

  StorageVolumeKind? inferKind(String? volumeName) {
    final lower = volumeName?.toLowerCase();
    if (lower == null || lower.isEmpty) return null;
    if (lower.contains('internal') ||
        lower.contains('primary') ||
        lower.contains('shared storage')) {
      return StorageVolumeKind.internal;
    }
    if (lower.contains('usb') ||
        lower.contains('otg') ||
        lower.contains('mass storage') ||
        lower.contains('flash') ||
        (lower.contains('drive') && !lower.contains('sd'))) {
      return StorageVolumeKind.connected;
    }
    if (lower.contains('sd')) return StorageVolumeKind.sdCard;
    return StorageVolumeKind.connected;
  }

  String sectionLabel(
    DeviceVolume? volume,
    StorageVolumeKind? kind,
    String? raw,
  ) {
    if (kind == StorageVolumeKind.internal) return 'Internal storage';
    if (kind == StorageVolumeKind.sdCard) {
      final name = volume?.name.trim() ?? raw?.trim() ?? '';
      if (name.isEmpty) return 'SD card';
      return name.toLowerCase().contains('sd') ? name : 'SD card ($name)';
    }
    if (volume != null && volume.name.trim().isNotEmpty) {
      return volume.name.trim();
    }
    if (raw != null && raw.trim().isNotEmpty) return raw.trim();
    return otherLabel;
  }

  final sections =
      <
        String,
        ({
          String label,
          StorageVolumeKind? kind,
          int order,
          String? volumeRoot,
          List<(String path, String? volume, List<T> items)> rawFolders,
        })
      >{};

  for (final MapEntry(key: (volumeName, path), value: members)
      in buckets.entries) {
    final matched = matchVolume(path, volumeName);
    final kind = matched?.kind ?? inferKind(volumeName);
    final order = switch (kind) {
      StorageVolumeKind.internal => 0,
      StorageVolumeKind.sdCard => 1,
      StorageVolumeKind.connected => 2,
      null => 3,
    };
    final label = sectionLabel(matched, kind, volumeName);
    final sectionKey = matched != null
        ? 'v:${kind?.name}:${matched.id}'
        : 'n:${kind?.name}:$label';
    final root = matched != null
        ? (matched.id.startsWith('/')
              ? matched.id
              : (matched.rootUri?.scheme == 'file'
                    ? matched.rootUri!.toFilePath()
                    : null))
        : null;
    final entry = sections.putIfAbsent(
      sectionKey,
      () => (
        label: label,
        kind: kind,
        order: order,
        volumeRoot: root,
        rawFolders: [],
      ),
    );
    entry.rawFolders.add((path, volumeName, members));
  }

  String trimSlash(String value) {
    var result = value;
    while (result.length > 1 &&
        (result.endsWith('/') || result.endsWith(r'\'))) {
      result = result.substring(0, result.length - 1);
    }
    return result;
  }

  String relativeToRoot(String path, String root, String fallbackName) {
    final cleanPath = trimSlash(path);
    final cleanRoot = trimSlash(root);
    if (cleanRoot.isEmpty || !_within(cleanPath, cleanRoot)) {
      return fallbackName;
    }
    if (cleanPath == cleanRoot) return fallbackName;
    var rest = cleanPath.substring(cleanRoot.length);
    if (rest.startsWith('/') || rest.startsWith(r'\')) {
      rest = rest.substring(1);
    }
    return rest.isEmpty ? fallbackName : rest.replaceAll(r'\', '/');
  }

  final built = <({int order, StorageFolderSection<T> section})>[];
  for (final entry in sections.values) {
    final fallbackRoot =
        entry.volumeRoot ?? _common(entry.rawFolders.map((item) => item.$1));
    final folders = <StorageFolder<T>>[];
    for (final (path, volumeName, members) in entry.rawFolders) {
      final (_, leaf) = splitMediaPath(path);
      final name = leaf.isEmpty ? path : leaf;
      final relative = relativeToRoot(path, fallbackRoot, name);
      folders.add(
        StorageFolder<T>(
          path: path,
          name: name,
          relativePath: relative,
          volume: volumeName,
          items: List.unmodifiable(List<T>.of(members)..sort(compareItems)),
        ),
      );
    }
    folders.sort((a, b) {
      final byName = compareMediaText(a.name, b.name);
      return byName != 0
          ? byName
          : compareMediaText(a.relativePath, b.relativePath);
    });
    built.add((
      order: entry.order,
      section: StorageFolderSection<T>(
        label: entry.label,
        kind: entry.kind,
        folders: List.unmodifiable(folders),
      ),
    ));
  }

  built.sort((a, b) {
    final byOrder = a.order.compareTo(b.order);
    return byOrder != 0
        ? byOrder
        : compareMediaText(a.section.label, b.section.label);
  });
  return List.unmodifiable([for (final item in built) item.section]);
}
