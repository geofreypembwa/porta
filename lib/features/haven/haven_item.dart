import '../files/file_details.dart';
import '../library/library_view.dart' show LibraryCategory;
import '../library/local_library.dart';

/// One file in Haven: the record saved beside its bytes.
class HavenItem {
  const HavenItem({
    required this.id,
    required this.name,
    required this.addedAt,
    this.original,
    this.bytes,
    this.modified,
  });

  static const format = 1;

  /// How the bytes are kept. Encryption, when it comes, is another value, so
  /// files can change over one at a time.
  static const protection = 'none';

  /// The random name of the two files on disk.
  final String id;
  final String name;

  /// Where the file was. Null when its record was lost.
  final Uri? original;
  final DateTime addedAt;
  final int? bytes;
  final DateTime? modified;

  FileDetails get details => FileDetails(name: name, byteLength: bytes);

  LibraryCategory get category =>
      LibraryCategory.of(LibraryFile(original ?? Uri(path: name), details));

  HavenItem renamed(String name) => HavenItem(
    id: id,
    name: name,
    addedAt: addedAt,
    original: original,
    bytes: bytes,
    modified: modified,
  );

  Map<String, Object?> toJson() => {
    'format': format,
    'protection': protection,
    'name': name,
    'from': original?.toString(),
    'at': addedAt.millisecondsSinceEpoch,
    'size': bytes,
    'modified': modified?.millisecondsSinceEpoch,
  };

  static HavenItem decode(String id, Map<String, dynamic> map) {
    if (map
        case {
          'format': format,
          'protection': protection,
          'name': final String name,
          'at': final int at,
        }
        when name.isNotEmpty) {
      final from = map['from'];
      final original = from is String ? Uri.tryParse(from) : null;
      return HavenItem(
        id: id,
        name: name,
        addedAt: DateTime.fromMillisecondsSinceEpoch(at),
        original: original?.scheme == 'file' ? original : null,
        bytes: map['size'] is int ? map['size'] as int : null,
        modified: map['modified'] is int
            ? DateTime.fromMillisecondsSinceEpoch(map['modified'] as int)
            : null,
      );
    }
    throw const FormatException('Damaged Haven record');
  }
}
