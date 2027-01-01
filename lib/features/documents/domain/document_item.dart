import '../../files/file_details.dart';
import '../../library/local_library.dart';
import 'document_format.dart';

/// One document known to the library. Built from the device index, files
/// saved in PORTA or desktop folders. Nothing here is read from the content.
class DocumentItem {
  const DocumentItem({
    required this.reference,
    required this.details,
    this.folder,
    this.volume,
    this.modified,
  });

  factory DocumentItem.fromLibraryFile(LibraryFile file) => DocumentItem(
    reference: file.reference,
    details: file.details,
    folder: file.reference.scheme == 'file' ? _parent(file.reference) : null,
  );

  final Uri reference;
  final FileDetails details;

  /// The containing folder, when known. Content URIs from the picker have
  /// none, so they appear in Library but not in Explore.
  final String? folder;
  final String? volume;
  final DateTime? modified;

  String get name => details.name;
  String? get extension => extensionOf(details.name);
  DocumentFormat? get format => documentFormatFor(extension);
  DocumentFamily get family => format?.family ?? DocumentFamily.other;
  LibraryFile get file => LibraryFile(reference, details);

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

/// What kind of place a saved position points to.
enum PositionUnit {
  page('Page'),
  line('Line'),
  sheet('Sheet'),
  slide('Slide'),
  part('Part');

  const PositionUnit(this.label);
  final String label;
}

/// Where someone stopped reading. [index] is zero-based; [total] is the
/// count the viewer reported, when it knows one.
class ReadingPosition {
  const ReadingPosition({
    required this.unit,
    required this.index,
    this.total,
    this.detail,
    required this.updated,
    this.name,
    this.byteLength,
  });

  final PositionUnit unit;
  final int index;
  final int? total;

  /// A finer location, such as the selected cell "B12".
  final String? detail;
  final DateTime updated;

  /// The file name and size, so Continue reading can list the file even when
  /// the library has not loaded it.
  final String? name;
  final int? byteLength;

  /// The same place, recorded under a new file name.
  ReadingPosition withName(String newName) => ReadingPosition(
    unit: unit,
    index: index,
    total: total,
    detail: detail,
    updated: updated,
    name: newName,
    byteLength: byteLength,
  );

  /// A position worth resuming: not the very start of the document.
  bool get meaningful => index > 0 || detail != null;

  String get label {
    final place = '${unit.label} ${index + 1}';
    final of = total == null ? place : '$place of $total';
    return detail == null ? of : '$of · $detail';
  }

  Map<String, Object?> toJson() => {
    'unit': unit.name,
    'index': index,
    'total': ?total,
    'detail': ?detail,
    'updated': updated.millisecondsSinceEpoch,
    'name': ?name,
    'bytes': ?byteLength,
  };

  static ReadingPosition? fromJson(Object? value) {
    if (value is! Map) return null;
    final unit = PositionUnit.values.asNameMap()[value['unit']];
    final index = value['index'];
    final updated = value['updated'];
    if (unit == null || index is! int || index < 0 || updated is! int) {
      return null;
    }
    final total = value['total'];
    final detail = value['detail'];
    final name = value['name'];
    final bytes = value['bytes'];
    return ReadingPosition(
      unit: unit,
      index: index,
      total: total is int && total > 0 ? total : null,
      detail: detail is String && detail.length <= 64 ? detail : null,
      updated: DateTime.fromMillisecondsSinceEpoch(updated),
      name: name is String && name.length <= 512 ? name : null,
      byteLength: bytes is int && bytes >= 0 ? bytes : null,
    );
  }
}

/// A place someone marked in a document.
class DocumentBookmark {
  const DocumentBookmark({
    required this.unit,
    required this.index,
    required this.label,
    required this.created,
  });

  final PositionUnit unit;
  final int index;
  final String label;
  final DateTime created;

  Map<String, Object?> toJson() => {
    'unit': unit.name,
    'index': index,
    'label': label,
    'created': created.millisecondsSinceEpoch,
  };

  static DocumentBookmark? fromJson(Object? value) {
    if (value is! Map) return null;
    final unit = PositionUnit.values.asNameMap()[value['unit']];
    final index = value['index'];
    final label = value['label'];
    final created = value['created'];
    if (unit == null ||
        index is! int ||
        index < 0 ||
        label is! String ||
        label.length > 120 ||
        created is! int) {
      return null;
    }
    return DocumentBookmark(
      unit: unit,
      index: index,
      label: label,
      created: DateTime.fromMillisecondsSinceEpoch(created),
    );
  }
}

/// A document someone opened, for Recently opened.
class OpenedDocument {
  const OpenedDocument(
    this.reference,
    this.name,
    this.opened, {
    this.byteLength,
  });

  final Uri reference;
  final String name;
  final DateTime opened;
  final int? byteLength;

  DocumentItem get item => DocumentItem(
    reference: reference,
    details: FileDetails(name: name, byteLength: byteLength),
    folder: reference.scheme == 'file'
        ? DocumentItem.fromLibraryFile(
            LibraryFile(reference, FileDetails(name: name)),
          ).folder
        : null,
  );

  Map<String, Object?> toJson() => {
    'uri': reference.toString(),
    'name': name,
    'opened': opened.millisecondsSinceEpoch,
    'bytes': ?byteLength,
  };

  static OpenedDocument? fromJson(Object? value) {
    if (value is! Map) return null;
    final uri = value['uri'];
    final name = value['name'];
    final opened = value['opened'];
    final bytes = value['bytes'];
    final reference = uri is String ? Uri.tryParse(uri) : null;
    if (reference == null ||
        name is! String ||
        name.isEmpty ||
        name.length > 512 ||
        opened is! int) {
      return null;
    }
    return OpenedDocument(
      reference,
      name,
      DateTime.fromMillisecondsSinceEpoch(opened),
      byteLength: bytes is int && bytes >= 0 ? bytes : null,
    );
  }
}
