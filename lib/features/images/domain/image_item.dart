import '../../files/file_details.dart';
import '../../library/local_library.dart';

/// Extensions PORTA lists as images. Some are listed but not yet viewable;
/// the viewer says so when one is opened.
const imageExtensions = {
  'jpg',
  'jpeg',
  'png',
  'gif',
  'webp',
  'bmp',
  'svg',
  'heic',
  'heif',
  'avif',
  'tif',
  'tiff',
};

bool isImageName(String name) {
  final dot = name.lastIndexOf('.');
  if (dot <= 0) return false;
  return imageExtensions.contains(name.substring(dot + 1).toLowerCase());
}

/// One image known to the library. Built from the device index, files saved
/// in PORTA or desktop folders. Nothing is read from the image itself.
class ImageItem {
  const ImageItem({
    required this.reference,
    required this.details,
    this.folder,
    this.volume,
    this.modified,
  });

  factory ImageItem.fromLibraryFile(LibraryFile file) => ImageItem(
    reference: file.reference,
    details: file.details,
    folder: file.reference.scheme == 'file' ? _parent(file.reference) : null,
  );

  final Uri reference;
  final FileDetails details;

  /// The containing folder, when known. Content URIs from the picker have
  /// none, so they appear in All images but not in Folders or Explore.
  final String? folder;
  final String? volume;
  final DateTime? modified;

  String get name => details.name;
  String? get extension => details.extension;
  LibraryFile get file => LibraryFile(reference, details);

  /// A file on this device that a thumbnail can be decoded from directly.
  bool get hasLocalPath => reference.scheme == 'file';

  /// Size and modification time, used to notice a replaced file.
  String? get signature {
    final size = details.byteLength;
    final stamp = modified?.millisecondsSinceEpoch;
    if (size == null && stamp == null) return null;
    return '$size:$stamp';
  }

  static String? _parent(Uri reference) {
    final path = reference.toFilePath();
    final index = path.lastIndexOf(RegExp(r'[/\\]'));
    return index <= 0 ? null : path.substring(0, index);
  }
}
