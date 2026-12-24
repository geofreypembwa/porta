enum FileCategory {
  images('Images', 'JPG, PNG, WebP'),
  videos('Videos', 'MP4, MKV, WebM'),
  audio('Audio', 'MP3, WAV, FLAC'),
  pdf('PDF', 'PDF documents'),
  office('Office', 'DOCX, XLSX, PPTX'),
  web('Web', 'HTML, HTM');

  const FileCategory(this.label, this.examples);

  final String label;
  final String examples;

  static FileCategory? fromExtension(String? extension) => switch (extension) {
    'jpg' ||
    'jpeg' ||
    'png' ||
    'gif' ||
    'webp' ||
    'bmp' ||
    'svg' ||
    'heic' ||
    'heif' => images,
    'mp4' ||
    'm4v' ||
    'mkv' ||
    'webm' ||
    'avi' ||
    'mov' ||
    '3gp' ||
    'mpeg' ||
    'mpg' ||
    'ts' ||
    'mts' ||
    'm2ts' ||
    'flv' ||
    'wmv' ||
    'asf' ||
    'ogv' => videos,
    'mp3' ||
    'wav' ||
    'flac' ||
    'm4a' ||
    'm4b' ||
    'aac' ||
    'ogg' ||
    'oga' ||
    'opus' ||
    'wma' ||
    'aif' ||
    'aiff' ||
    'aifc' ||
    'amr' ||
    'mka' ||
    'wv' ||
    'ape' => audio,
    'pdf' => pdf,
    'doc' || 'docx' || 'xls' || 'xlsx' || 'ppt' || 'pptx' => office,
    'html' || 'htm' || 'xhtml' => web,
    _ => null,
  };
}

class FileDetails {
  const FileDetails({required this.name, this.byteLength, this.mimeType});

  final String name;
  final int? byteLength;
  final String? mimeType;

  FileDetails copyWithName(String newName) =>
      FileDetails(name: newName, byteLength: byteLength, mimeType: mimeType);

  String? get extension {
    final dot = name.lastIndexOf('.');
    if (dot <= 0 || dot == name.length - 1) return null;
    return name.substring(dot + 1).toLowerCase();
  }

  FileCategory? get category => FileCategory.fromExtension(extension);

  String get sizeLabel {
    final bytes = byteLength;
    if (bytes == null || bytes < 0) return 'Unavailable';
    if (bytes == 1) return '1 byte';
    if (bytes < 1024) return '$bytes bytes';

    const units = ['KiB', 'MiB', 'GiB', 'TiB'];
    var value = bytes / 1024;
    var unit = 0;
    while (value >= 1024 && unit < units.length - 1) {
      value /= 1024;
      unit++;
    }
    return '${value.toStringAsFixed(1)} ${units[unit]}';
  }
}
