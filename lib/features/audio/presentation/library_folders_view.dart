import 'package:material_ui/material_ui.dart';

import '../../device_library/device_library.dart';
import '../audio_services.dart';
import '../data/audio_library.dart';
import '../domain/audio_groups.dart';
import 'audio_common.dart';
import 'collection_screens.dart';
import 'track_list_view.dart';

/// Where a folder of audio is stored, for Library's Folders tab.
enum AudioStorage {
  internal('Internal storage', Icons.phone_android_outlined),
  sdCard('SD card', Icons.sd_card_outlined),
  other('Other locations', Icons.folder_outlined);

  const AudioStorage(this.label, this.icon);

  final String label;
  final IconData icon;
}

/// Classifies a folder by its storage [volume] name, as Android's device
/// index reports it, and its [path]. Mounted volumes are the most reliable
/// source; the path patterns cover folders added without the device index.
AudioStorage storageOf({
  required String? volume,
  required String path,
  List<DeviceVolume> mounted = const [],
}) {
  if (volume != null) {
    for (final candidate in mounted) {
      if (candidate.name != volume) continue;
      return switch (candidate.kind) {
        StorageVolumeKind.internal => AudioStorage.internal,
        StorageVolumeKind.sdCard => AudioStorage.sdCard,
        StorageVolumeKind.connected => AudioStorage.other,
      };
    }
    final lower = volume.toLowerCase();
    if (lower.contains('internal') || lower.contains('phone')) {
      return AudioStorage.internal;
    }
    if (RegExp(r'\bsd\b|sd card|sdcard').hasMatch(lower)) {
      return AudioStorage.sdCard;
    }
  }
  if (path.startsWith('/storage/emulated/') || path == '/storage/emulated') {
    return AudioStorage.internal;
  }
  // Android mounts removable cards as /storage/XXXX-XXXX.
  if (RegExp(r'^/storage/[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}(/|$)').hasMatch(path)) {
    return AudioStorage.sdCard;
  }
  return AudioStorage.other;
}

/// The folder's own name. A storage root is named after its volume in the
/// folder tree, which would repeat the group heading here.
String folderLabel(AudioFolder folder) {
  final (_, name) = splitPath(folder.path);
  return name.isEmpty ? folder.name : name;
}

/// Every folder that directly holds audio, below [roots], in tree order.
List<AudioFolder> audioFoldersIn(List<AudioFolder> roots) {
  final found = <AudioFolder>[];
  void visit(AudioFolder folder) {
    if (folder.tracks.isNotEmpty) found.add(folder);
    folder.folders.forEach(visit);
  }

  roots.forEach(visit);
  return found;
}

/// Library's Folders tab: each folder that holds audio, grouped under
/// Internal storage, SD card and Other locations (only those present).
/// A folder opens as a track list inside Library; Explore is separate.
class LibraryFoldersView extends StatelessWidget {
  const LibraryFoldersView({super.key, required this.library});

  final AudioLibrary library;

  @override
  Widget build(BuildContext context) {
    final mounted = library.device?.mountedVolumes ?? const <DeviceVolume>[];
    final groups = <AudioStorage, List<AudioFolder>>{
      for (final storage in AudioStorage.values) storage: [],
    };
    for (final folder in audioFoldersIn(library.folders)) {
      groups[storageOf(
            volume: folder.volume,
            path: folder.path,
            mounted: mounted,
          )]!
          .add(folder);
    }
    for (final folders in groups.values) {
      folders.sort((a, b) => compareText(folderLabel(a), folderLabel(b)));
    }
    final present = [
      for (final MapEntry(:key, :value) in groups.entries)
        if (value.isNotEmpty) (storage: key, folders: value),
    ];
    if (present.isEmpty) {
      return ListView(
        key: const PageStorageKey('library-folders'),
        children: [
          ListTile(
            leading: const Icon(Icons.folder_outlined),
            title: Text(
              library.loaded
                  ? 'No audio folders found yet.'
                  : 'Loading your audio library…',
            ),
          ),
        ],
      );
    }
    final colors = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return ListView(
      key: const PageStorageKey('library-folders'),
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
      children: [
        for (final (:storage, :folders) in present) ...[
          Semantics(
            header: true,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 16, 8, 6),
              child: Row(
                children: [
                  Icon(storage.icon, size: 20, color: colors.primary),
                  const SizedBox(width: 10),
                  Expanded(child: Text(storage.label, style: text.titleMedium)),
                  Text(
                    countLabel(folders.length, 'folder'),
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
                  folderLabel(folder),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  '${countLabel(folder.tracks.length, 'track')} · ${folder.path}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => openLibraryFolder(context, folder.path),
              ),
            ),
        ],
      ],
    );
  }
}

/// Opens the folder at [path] as a track list inside Library. Back returns
/// to the Folders tab.
Future<void> openLibraryFolder(BuildContext context, String path) =>
    Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => _LibraryFolderPage(path: path)),
    );

class _LibraryFolderPage extends StatelessWidget {
  const _LibraryFolderPage({required this.path});

  final String path;

  AudioFolder? _find(List<AudioFolder> folders) {
    for (final folder in folders) {
      if (folder.path == path) return folder;
      final found = _find(folder.folders);
      if (found != null) return found;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final audio = AudioScope.of(context);
    final library = audio.loadedLibrary!;
    // Looked up on every library change, so a refresh shows new files and a
    // removed folder (for example on an ejected SD card) says so.
    return ListenableBuilder(
      listenable: library,
      builder: (context, _) {
        final folder = _find(library.folders);
        final storage = storageOf(
          volume: folder?.volume,
          path: path,
          mounted: library.device?.mountedVolumes ?? const [],
        );
        return AudioPage(
          title: folder == null ? 'Folder' : folderLabel(folder),
          body: folder == null
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Text('This folder is no longer available.'),
                  ),
                )
              : TrackListView(
                  key: ValueKey(path),
                  storageKey: 'library-folder:$path',
                  sortKey: 'tracks',
                  tracks: folder.tracks,
                  emptyMessage: 'No audio in this folder.',
                  onOpenAlbum: (track) => openAlbumOf(context, track),
                  onOpenArtist: (track) => openArtistOf(context, track),
                  header: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                    child: Row(
                      children: [
                        Icon(
                          storage.icon,
                          size: 18,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '${storage.label} · $path',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
        );
      },
    );
  }
}
