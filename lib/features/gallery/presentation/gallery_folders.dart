import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../device_library/device_library.dart';
import '../../images/image_services.dart';
import '../../video/video_services.dart';
import '../data/gallery_store.dart';
import '../domain/gallery_item.dart';
import 'gallery_collections.dart' show countOf;
import 'gallery_screen.dart' show GalleryHost;

String folderName(String folder) =>
    folder
        .split(RegExp(r'[/\\]'))
        .where((part) => part.isNotEmpty)
        .lastOrNull ??
    folder;

/// Chooses what Gallery shows: the camera, and any folder that holds photos
/// or clips. Nothing is moved or copied.
Future<void> showGalleryFolders(
  BuildContext context,
  GalleryStore store,
  GalleryHost host,
  List<GalleryItem> known,
) {
  final images = ImageScope.of(context);
  final video = VideoScope.of(context);
  final counts = <String, int>{for (final folder in store.folders) folder: 0};
  for (final item in known) {
    final folder = item.folder;
    if (folder != null && !isCameraFolder(folder)) {
      counts[folder] = (counts[folder] ?? 0) + 1;
    }
  }
  final folders = counts.keys.toList()
    ..sort(
      (a, b) =>
          folderName(a).toLowerCase().compareTo(folderName(b).toLowerCase()),
    );

  Future<void> addFromDisk() async {
    final path = await host.pickFolder?.call();
    if (path == null) return;
    // Images and Videos have to look there before Gallery can show it.
    try {
      await images.store.addFolder(path);
      await video.store.addVideoFolder(path);
    } on Exception {
      // Their screens report storage problems; the folder still works now.
    }
    await store.addFolder(path);
    if (!folders.contains(path)) folders.add(path);
    unawaited(images.loadedLibrary?.reload());
    unawaited(video.loadedLibrary?.reload());
  }

  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheet) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(sheet).height * .85,
        ),
        child: ListenableBuilder(
          listenable: Listenable.merge([store, host.device]),
          builder: (context, _) => ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.only(bottom: 16),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
                child: Text(
                  'What Gallery shows',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Text('Files stay where they are.'),
              ),
              SwitchListTile(
                title: const Text('Camera'),
                subtitle: const Text(
                  'Photos and clips in DCIM, without screenshots',
                ),
                value: store.camera,
                onChanged: (value) => unawaited(store.setCamera(value)),
              ),
              for (final folder in folders)
                CheckboxListTile(
                  title: Text(folderName(folder)),
                  subtitle: Text(
                    '${countOf(counts[folder] ?? 0)} · $folder',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  value: store.folders.any((f) => isInFolder(folder, f)),
                  // A folder inside a chosen one comes with it.
                  onChanged:
                      store.folders.any(
                        (f) => f != folder && isInFolder(folder, f),
                      )
                      ? null
                      : (value) => unawaited(
                          value == true
                              ? store.addFolder(folder)
                              : store.removeFolder(folder),
                        ),
                ),
              if (host.device.access == DeviceAccess.granted)
                SwitchListTile(
                  title: const Text('Pictures from other apps'),
                  subtitle: const Text(
                    'WhatsApp and others keep theirs in Android/media. Images '
                    'and Videos list them too. Their folders appear here once '
                    'they are found.',
                  ),
                  value: host.device.appMedia,
                  onChanged: (value) =>
                      unawaited(host.device.setAppMedia(value)),
                ),
              if (host.pickFolder != null)
                ListTile(
                  leading: const Icon(Icons.create_new_folder_outlined),
                  title: const Text('Add a folder…'),
                  onTap: () => unawaited(addFromDisk()),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}
