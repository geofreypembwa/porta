import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../audio/audio_services.dart';
import '../documents/document_services.dart';
import '../images/image_services.dart';
import '../video/video_services.dart';
import 'settings_host.dart';

/// Library & storage on desktop: the folders PORTA lists for each kind of
/// file. Android has its own screen, because it indexes shared storage.
class LibraryFoldersScreen extends StatelessWidget {
  const LibraryFoldersScreen({super.key, required this.host});

  final SettingsHost host;

  @override
  Widget build(BuildContext context) {
    final audio = AudioScope.of(context);
    final video = VideoScope.of(context);
    final documents = DocumentScope.of(context);
    final images = ImageScope.of(context);
    final pick = host.pickFolder;
    return Scaffold(
      appBar: AppBar(title: const Text('Library & storage')),
      body: ListenableBuilder(
        listenable: Listenable.merge([
          audio.store,
          video.store,
          documents.store,
          images.store,
        ]),
        builder: (context, _) {
          final groups =
              <
                (
                  String,
                  List<String>,
                  Future<void> Function(String),
                  Future<void> Function(String),
                  Future<void> Function()?,
                )
              >[
                (
                  'Images',
                  images.store.folders,
                  images.store.addFolder,
                  images.store.removeFolder,
                  () async => images.loadedLibrary?.reload(),
                ),
                (
                  'Videos',
                  video.store.videoFolders,
                  video.store.addVideoFolder,
                  video.store.removeVideoFolder,
                  () async => video.loadedLibrary?.reload(),
                ),
                (
                  'Audio',
                  audio.store.musicFolders,
                  audio.store.addMusicFolder,
                  audio.store.removeMusicFolder,
                  () async => audio.loadedLibrary?.reload(),
                ),
                (
                  'Documents',
                  documents.store.folders,
                  documents.store.addFolder,
                  documents.store.removeFolder,
                  () async => documents.loadedLibrary?.reload(),
                ),
              ];
          return ListView(
            padding: EdgeInsets.only(
              bottom: 24 + MediaQuery.paddingOf(context).bottom,
            ),
            children: [
              const ListTile(
                leading: Icon(Icons.info_outline),
                title: Text('Choose where PORTA looks'),
                subtitle: Text(
                  'PORTA lists files from the folders below and from files you open. It scans only on this device, never reads inside files to list them, and never changes them. Remove a folder to stop listing its files.',
                ),
              ),
              for (final (label, folders, add, remove, reload) in groups) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
                  child: Text(
                    label,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                if (folders.isEmpty)
                  const ListTile(title: Text('No folders added')),
                for (final folder in folders)
                  ListTile(
                    leading: const Icon(Icons.folder_outlined),
                    title: Text(folder, maxLines: 2),
                    trailing: IconButton(
                      tooltip: 'Remove folder',
                      icon: const Icon(Icons.close),
                      onPressed: () async {
                        await remove(folder);
                        unawaited(reload?.call());
                      },
                    ),
                  ),
                if (pick != null)
                  ListTile(
                    leading: const Icon(Icons.create_new_folder_outlined),
                    title: Text('Add a folder for ${label.toLowerCase()}'),
                    onTap: () async {
                      final folder = await pick();
                      if (folder == null) return;
                      await add(folder);
                      unawaited(reload?.call());
                    },
                  ),
              ],
            ],
          );
        },
      ),
    );
  }
}
