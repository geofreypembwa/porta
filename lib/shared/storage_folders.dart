import 'package:material_ui/material_ui.dart';

/// Where a folder is stored. Library views group their Folders tab by it.
enum StorageLocation {
  internal('Internal storage', Icons.phone_android_outlined),
  sdCard('SD card', Icons.sd_card_outlined),
  other('Other locations', Icons.folder_outlined);

  const StorageLocation(this.label, this.icon);

  final String label;
  final IconData icon;
}

/// Classifies a folder by its storage [volume] name, as Android's device
/// index reports it, and its [path].
///
/// [volumes] maps mounted volume names to their location and is the most
/// reliable source (see `DeviceLibrary.volumeLocations`). Name and path
/// patterns cover folders added without the device index; anything else,
/// including every desktop folder, is [StorageLocation.other].
StorageLocation storageOf({
  required String? volume,
  required String path,
  Map<String, StorageLocation> volumes = const {},
}) {
  if (volume != null) {
    if (volumes[volume] case final known?) return known;
    final lower = volume.toLowerCase();
    if (lower.contains('internal') || lower.contains('phone')) {
      return StorageLocation.internal;
    }
    if (RegExp(r'\bsd\b|sd card|sdcard').hasMatch(lower)) {
      return StorageLocation.sdCard;
    }
  }
  if (path.startsWith('/storage/emulated/') || path == '/storage/emulated') {
    return StorageLocation.internal;
  }
  // Android mounts removable cards as /storage/XXXX-XXXX.
  if (RegExp(r'^/storage/[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}(/|$)').hasMatch(path)) {
    return StorageLocation.sdCard;
  }
  return StorageLocation.other;
}

/// The last segment of [path], or [fallback] when it has none. Storage roots
/// are named after their volume in folder trees, which would repeat the
/// group heading in a Folders tab.
String folderNameOf(String path, {required String fallback}) {
  final trimmed = path.length > 1 && (path.endsWith('/') || path.endsWith(r'\'))
      ? path.substring(0, path.length - 1)
      : path;
  final index = trimmed.lastIndexOf(RegExp(r'[/\\]'));
  final name = index < 0 ? trimmed : trimmed.substring(index + 1);
  return name.isEmpty ? fallback : name;
}

/// One row of a Folders tab.
typedef StorageFolderEntry = ({
  String name,
  String path,
  String? volume,

  /// What the folder holds, for example "12 tracks".
  String detail,
  VoidCallback open,
});

/// A Library Folders tab: folders that hold media, flat, grouped under
/// Internal storage, SD card and Other locations (only the groups present),
/// each sorted by name. Shared by Audio, Videos, Images and Documents.
class StorageGroupedFolders extends StatelessWidget {
  const StorageGroupedFolders({
    super.key,
    required this.entries,
    required this.storageKey,
    this.volumes = const {},
    this.loaded = true,
    this.emptyText = 'No folders found yet.',
    this.compareNames,
  });

  final List<StorageFolderEntry> entries;
  final String storageKey;
  final Map<String, StorageLocation> volumes;
  final bool loaded;
  final String emptyText;
  final int Function(String a, String b)? compareNames;

  @override
  Widget build(BuildContext context) {
    final groups = <StorageLocation, List<StorageFolderEntry>>{
      for (final location in StorageLocation.values) location: [],
    };
    for (final entry in entries) {
      groups[storageOf(
            volume: entry.volume,
            path: entry.path,
            volumes: volumes,
          )]!
          .add(entry);
    }
    final compare =
        compareNames ?? (a, b) => a.toLowerCase().compareTo(b.toLowerCase());
    for (final list in groups.values) {
      list.sort((a, b) => compare(a.name, b.name));
    }
    final present = [
      for (final MapEntry(:key, :value) in groups.entries)
        if (value.isNotEmpty) (location: key, folders: value),
    ];
    if (present.isEmpty) {
      return ListView(
        key: PageStorageKey(storageKey),
        children: [
          ListTile(
            leading: const Icon(Icons.folder_outlined),
            title: Text(loaded ? emptyText : 'Loading your library…'),
          ),
        ],
      );
    }
    final colors = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return ListView(
      key: PageStorageKey(storageKey),
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
      children: [
        for (final (:location, :folders) in present) ...[
          Semantics(
            header: true,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 16, 8, 6),
              child: Row(
                children: [
                  Icon(location.icon, size: 20, color: colors.primary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(location.label, style: text.titleMedium),
                  ),
                  Text(
                    folders.length == 1
                        ? '1 folder'
                        : '${folders.length} folders',
                    style: TextStyle(color: colors.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ),
          for (final folder in folders)
            Card(
              child: ListTile(
                leading: const Icon(Icons.folder_outlined),
                title: Text(
                  folder.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  '${folder.detail} · ${folder.path}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: folder.open,
              ),
            ),
        ],
      ],
    );
  }
}

/// A heading line for a folder page opened from a Folders tab: the storage
/// location and the full path.
class StorageFolderCaption extends StatelessWidget {
  const StorageFolderCaption({
    super.key,
    required this.path,
    required this.location,
  });

  final String path;
  final StorageLocation location;

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: Row(
        children: [
          Icon(location.icon, size: 18, color: muted),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '${location.label} · $path',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: muted),
            ),
          ),
        ],
      ),
    );
  }
}
