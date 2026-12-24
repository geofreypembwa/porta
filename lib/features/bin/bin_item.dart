import '../files/file_details.dart';
import '../library/library_view.dart' show LibraryCategory;
import '../library/local_library.dart';

/// A file waiting in PORTA's bin. [original] is where it was, [stored] is the
/// file in the hidden bin folder, and [name] is its file name for display.
class BinItem {
  const BinItem({
    required this.original,
    required this.stored,
    required this.name,
    required this.deletedAt,
    this.bytes,
    this.title,
    this.artist,
  });

  /// Files stay in the bin this long before PORTA removes them for good.
  static const keepDays = 30;

  final Uri original;
  final Uri stored;
  final String name;
  final DateTime deletedAt;
  final int? bytes;

  /// A song's title and artist, when Audio knew them.
  final String? title;
  final String? artist;

  /// When PORTA removes the file for good.
  DateTime get expires => deletedAt.add(const Duration(days: keepDays));

  LibraryCategory get category => LibraryCategory.of(
    LibraryFile(original, FileDetails(name: name, byteLength: bytes)),
  );

  Map<String, Object?> toJson() => {
    'from': original.toString(),
    'to': stored.toString(),
    'name': name,
    'at': deletedAt.millisecondsSinceEpoch,
    if (bytes != null) 'size': bytes,
    if (title != null) 'title': title,
    if (artist != null) 'artist': artist,
  };

  static BinItem? decode(Object? value) {
    if (value is! Map<String, dynamic>) return null;
    final from = value['from'] is String ? Uri.tryParse(value['from']) : null;
    final to = value['to'] is String ? Uri.tryParse(value['to']) : null;
    final name = value['name'];
    final at = value['at'];
    if (from == null || to == null || name is! String || at is! int) {
      return null;
    }
    if (from.scheme != 'file' || to.scheme != 'file') return null;
    return BinItem(
      original: from,
      stored: to,
      name: name,
      deletedAt: DateTime.fromMillisecondsSinceEpoch(at),
      bytes: value['size'] is int ? value['size'] as int : null,
      title: value['title'] is String ? value['title'] as String : null,
      artist: value['artist'] is String ? value['artist'] as String : null,
    );
  }
}
