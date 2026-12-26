import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// A bounded JSON document replaced atomically on every save.
///
/// Writes are serialized. Each save writes a flushed temporary file and then
/// renames it over the previous version, so an interrupted write leaves the
/// last complete document in place.
class JsonFile {
  JsonFile(this._locate, {required this.maxBytes});

  final Future<File> Function() _locate;
  final int maxBytes;
  Future<void> _pending = Future.value();

  /// Returns the stored object, an empty map when the file does not exist yet,
  /// or throws [FormatException] for damaged or oversized content.
  Future<Map<String, dynamic>> read() async {
    final file = await _locate();
    final RandomAccessFile handle;
    try {
      handle = await file.open();
    } on PathNotFoundException {
      return {};
    }
    try {
      final bytes = await handle.read(maxBytes + 1);
      if (bytes.length > maxBytes) throw const FormatException('Too large');
      final data = jsonDecode(utf8.decode(bytes));
      if (data is! Map<String, dynamic>) throw const FormatException();
      return data;
    } finally {
      await handle.close();
    }
  }

  Future<void> write(Map<String, Object?> data) {
    final next = _pending.then((_) async {
      final bytes = utf8.encode(jsonEncode(data));
      if (bytes.length > maxBytes) throw const FormatException('Too large');
      final file = await _locate();
      await file.parent.create(recursive: true);
      final temporary = File('${file.path}.tmp');
      await temporary.writeAsBytes(bytes, flush: true);
      await temporary.rename(file.path);
    });
    _pending = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  /// Copies a file that could not be read to `<name>.damaged`, so that a later
  /// write is not the end of what it held.
  Future<void> keepAside() async {
    try {
      final file = await _locate();
      if (await file.exists()) await file.copy('${file.path}.damaged');
    } on FileSystemException {
      // Nothing more can be done for it.
    }
  }

  /// Completes after every queued write has finished.
  Future<void> get idle => _pending;
}
