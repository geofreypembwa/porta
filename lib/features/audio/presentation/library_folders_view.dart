import 'package:material_ui/material_ui.dart';

import '../../../shared/storage_folders.dart';
import '../audio_services.dart';
import '../data/audio_library.dart';
import '../domain/audio_groups.dart';
import 'audio_common.dart';
import 'collection_screens.dart';
import 'track_list_view.dart';

/// The folder's own name. A storage root is named after its volume in the
/// folder tree, which would repeat the group heading here.
String folderLabel(AudioFolder folder) =>
    folderNameOf(folder.path, fallback: folder.name);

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
  Widget build(BuildContext context) => StorageGroupedFolders(
    storageKey: 'library-folders',
    volumes: library.device?.volumeLocations ?? const {},
    loaded: library.loaded,
    emptyText: 'No audio folders found yet.',
    compareNames: compareText,
    entries: [
      for (final folder in audioFoldersIn(library.folders))
        (
          name: folderLabel(folder),
          path: folder.path,
          volume: folder.volume,
          detail: countLabel(folder.tracks.length, 'track'),
          open: () => openLibraryFolder(context, folder.path),
        ),
    ],
  );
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
                  header: StorageFolderCaption(
                    path: path,
                    location: storageOf(
                      volume: folder.volume,
                      path: path,
                      volumes: library.device?.volumeLocations ?? const {},
                    ),
                  ),
                ),
        );
      },
    );
  }
}
