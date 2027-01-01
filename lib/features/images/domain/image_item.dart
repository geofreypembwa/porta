import '../../files/file_details.dart';
import '../../library/local_library.dart';
import '../exif_info.dart';
import '../formats/detect.dart';

/// Extensions PORTA lists as images. HEIC and AVIF open only where the system
/// can decode them; the viewer says so elsewhere.
const imageExtensions = {
  'jpg',
  'jpeg',
  'png',
  'gif',
  'webp',
  'bmp',
  'heic',
  'heif',
  'avif',
  ...pictureExtensions,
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
    this.taken,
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

  /// When the camera says the picture was taken, once PORTA has read it.
  final DateTime? taken;

  /// The best date known: the camera's, then one in the name, then when the
  /// file last changed. Copying a photo changes the last one, not the others.
  DateTime? get date => taken ?? dateFromName(name) ?? modified;

  ImageItem withTaken(DateTime? value) => ImageItem(
    reference: reference,
    details: details,
    folder: folder,
    volume: volume,
    modified: modified,
    taken: value,
  );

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
