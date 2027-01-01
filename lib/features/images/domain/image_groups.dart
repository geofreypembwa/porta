import '../../../shared/file_labels.dart';
import '../../media/camera_folder.dart';
import 'image_item.dart';

/// One-tap filters above All images. [includes] looks only at what the
/// library already knows; no picture is opened for it.
enum ImageKind {
  camera('Camera'),
  screenshots('Screenshots'),
  gifs('GIFs'),
  large('Over 10 MB');

  const ImageKind(this.label);

  final String label;

  static const largeFrom = 10 * 1024 * 1024;

  bool includes(ImageItem item) => switch (this) {
    camera =>
      item.folder != null &&
          isCameraFolder(item.folder!) &&
          !isScreenshot(item.name, item.folder),
    screenshots => isScreenshot(item.name, item.folder),
    gifs => item.extension == 'gif',
    large => (item.details.byteLength ?? 0) >= largeFrom,
  };
}

/// A folder with pictures directly in it.
class ImageFolder {
  const ImageFolder({
    required this.path,
    required this.name,
    required this.count,
    required this.cover,
    this.within,
    this.bytes,
  });

  final String path;
  final String name;
  final int count;

  /// What its pictures take up, or null when any size is unknown.
  final int? bytes;

  /// Its newest picture.
  final ImageItem cover;

  /// The folder above, given only when another folder has the same name.
  final String? within;
}

List<String> _parts(String folder) =>
    folder.split(RegExp(r'[/\\]')).where((part) => part.isNotEmpty).toList();

String imageFolderName(String folder) => folderTitle(folder);

/// Where people look first: the camera, screenshots, chat pictures and
/// downloads, then everything else.
int _rank(String folder) {
  if (isCameraFolder(folder)) return 0;
  if (isScreenshot('', folder)) return 1;
  final parts = _parts(folder.toLowerCase());
  if (parts.any((part) => part.startsWith('whatsapp'))) return 2;
  if (parts.lastOrNull case 'download' || 'downloads') return 3;
  return 4;
}

/// The folders of [items], the usual ones first and the rest by name.
List<ImageFolder> imageFolders(Iterable<ImageItem> items) {
  final counts = <String, int>{};
  final covers = <String, (ImageItem, DateTime?)>{};
  final bytes = <String, int>{};
  final unsized = <String>{};
  for (final item in items) {
    final folder = item.folder;
    if (folder == null || folder.isEmpty) continue;
    counts.update(folder, (count) => count + 1, ifAbsent: () => 1);
    if (item.details.byteLength case final size?) {
      bytes.update(folder, (total) => total + size, ifAbsent: () => size);
    } else {
      unsized.add(folder);
    }
    final date = item.date;
    final best = covers[folder];
    if (best == null ||
        date != null && (best.$2 == null || date.isAfter(best.$2!))) {
      covers[folder] = (item, date);
    }
  }
  final names = <String, int>{};
  for (final folder in counts.keys) {
    names.update(
      imageFolderName(folder).toLowerCase(),
      (count) => count + 1,
      ifAbsent: () => 1,
    );
  }
  final folders = [
    for (final MapEntry(key: path, value: count) in counts.entries)
      ImageFolder(
        path: path,
        name: imageFolderName(path),
        count: count,
        cover: covers[path]!.$1,
        bytes: unsized.contains(path) ? null : bytes[path],
        within: names[imageFolderName(path).toLowerCase()]! > 1
            ? _parts(path).reversed.skip(1).firstOrNull
            : null,
      ),
  ];
  return folders..sort((a, b) {
    final rank = _rank(a.path).compareTo(_rank(b.path));
    if (rank != 0) return rank;
    final name = a.name.toLowerCase().compareTo(b.name.toLowerCase());
    return name != 0 ? name : a.path.compareTo(b.path);
  });
}
