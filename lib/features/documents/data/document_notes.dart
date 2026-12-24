import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../../audio/data/json_file.dart';

/// What a mark does to the text it covers.
enum MarkKind {
  highlight('Highlight'),
  underline('Underline'),
  strike('Strikethrough'),
  note('Note');

  const MarkKind(this.label);
  final String label;
}

/// One rectangle of a mark, in the page's own units (PDF points, origin at
/// the bottom left), so it stays right at every zoom.
class MarkRect {
  const MarkRect(this.left, this.top, this.right, this.bottom);

  final double left;
  final double top;
  final double right;
  final double bottom;

  List<double> toJson() => [left, top, right, bottom];

  static MarkRect? fromJson(Object? json) {
    if (json is! List || json.length != 4) return null;
    final values = [for (final value in json) value];
    if (values.any((v) => v is! num || !v.isFinite)) return null;
    return MarkRect(
      (values[0] as num).toDouble(),
      (values[1] as num).toDouble(),
      (values[2] as num).toDouble(),
      (values[3] as num).toDouble(),
    );
  }
}

/// A highlight, underline, strikethrough or note kept by PORTA beside a PDF.
/// A note with no [rects] belongs to the whole page.
class DocumentMark {
  DocumentMark({
    required this.kind,
    required this.page,
    this.rects = const [],
    this.excerpt = '',
    this.note = '',
    DateTime? created,
  }) : created = created ?? DateTime.now();

  final MarkKind kind;

  /// First page is 1.
  final int page;
  final List<MarkRect> rects;

  /// The text the mark covers, shortened.
  final String excerpt;
  final String note;
  final DateTime created;

  static const maxRects = 60;
  static const maxExcerpt = 300;
  static const maxNote = 2000;

  Map<String, Object?> toJson() => {
    'k': kind.name,
    'p': page,
    'r': [for (final rect in rects) rect.toJson()],
    if (excerpt.isNotEmpty) 't': excerpt,
    if (note.isNotEmpty) 'n': note,
    'c': created.millisecondsSinceEpoch,
  };

  static DocumentMark? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    final kind = MarkKind.values.asNameMap()[json['k']];
    final page = json['p'];
    final created = json['c'];
    if (kind == null ||
        page is! int ||
        page < 1 ||
        page > 100000 ||
        created is! int) {
      return null;
    }
    final rects = <MarkRect>[
      if (json['r'] case final List<dynamic> list)
        for (final entry in list.take(maxRects)) ?MarkRect.fromJson(entry),
    ];
    String text(Object? value, int max) =>
        value is String ? value.substring(0, value.length.clamp(0, max)) : '';
    return DocumentMark(
      kind: kind,
      page: page,
      rects: rects,
      excerpt: text(json['t'], maxExcerpt),
      note: text(json['n'], maxNote),
      created: DateTime.fromMillisecondsSinceEpoch(created),
    );
  }
}

/// Marks and notes on documents. They live in app-private storage, never
/// inside the document, so the original file is not touched. Bounded: at most
/// [maxMarksPerDocument] marks on a document and [maxDocuments] documents.
class DocumentNotes extends ChangeNotifier {
  DocumentNotes({this._file});

  factory DocumentNotes.persistent() => DocumentNotes(
    file: JsonFile(() async {
      final support = await getApplicationSupportDirectory();
      return File.fromUri(support.uri.resolve('porta-document-notes-v1.json'));
    }, maxBytes: 4 << 20),
  );

  static const maxMarksPerDocument = 500;
  static const maxDocuments = 200;

  final JsonFile? _file;
  final _marks = <String, List<DocumentMark>>{};
  bool _disposed = false;

  int get documentCount => _marks.length;
  int get markCount =>
      _marks.values.fold(0, (total, marks) => total + marks.length);

  /// Every mark on the document, oldest first.
  List<DocumentMark> marksFor(Uri reference) =>
      List.unmodifiable(_marks[reference.toString()] ?? const []);

  List<DocumentMark> marksOnPage(Uri reference, int page) => [
    for (final mark in _marks[reference.toString()] ?? const <DocumentMark>[])
      if (mark.page == page) mark,
  ];

  Future<void> load() async {
    try {
      final data = await _file?.read() ?? const <String, dynamic>{};
      if (data['docs'] case final Map<String, dynamic> docs) {
        for (final MapEntry(:key, :value) in docs.entries.take(maxDocuments)) {
          if (value is! List || Uri.tryParse(key) == null) continue;
          final marks = [
            for (final entry in value.take(maxMarksPerDocument))
              ?DocumentMark.fromJson(entry),
          ];
          if (marks.isNotEmpty) _marks[key] = marks;
        }
      }
    } on Object {
      // A damaged file starts empty; it is replaced on the next change.
    }
    _notify();
  }

  /// Adds [marks] to the document. Throws [StateError] when it already has
  /// [maxMarksPerDocument]; the oldest document is dropped to make room for a
  /// new one beyond [maxDocuments].
  Future<void> add(Uri reference, List<DocumentMark> marks) {
    final key = reference.toString();
    final list = _marks[key] ?? [];
    if (list.length + marks.length > maxMarksPerDocument) {
      throw StateError('Mark limit reached');
    }
    if (!_marks.containsKey(key) && _marks.length >= maxDocuments) {
      _marks.remove(_marks.keys.first);
    }
    _marks[key] = [...list, ...marks];
    return _save();
  }

  Future<void> remove(Uri reference, DocumentMark mark) {
    final key = reference.toString();
    final list = _marks[key];
    if (list == null) return Future.value();
    _marks[key] = [
      for (final other in list)
        if (!identical(other, mark)) other,
    ];
    if (_marks[key]!.isEmpty) _marks.remove(key);
    return _save();
  }

  /// Keeps the marks on a document that PORTA renamed or moved.
  Future<void> replaceReference(Uri from, Uri to) {
    final marks = _marks.remove(from.toString());
    if (marks == null) return Future.value();
    _marks[to.toString()] = marks;
    return _save();
  }

  /// Drops the marks on a document that PORTA deleted.
  Future<void> forgetReference(Uri reference) {
    if (_marks.remove(reference.toString()) == null) return Future.value();
    return _save();
  }

  /// Forgets every mark on every document. Files are not touched.
  Future<void> clear() {
    _marks.clear();
    return _save();
  }

  Future<void> _save() async {
    _notify();
    await _file?.write({
      'docs': {
        for (final MapEntry(:key, :value) in _marks.entries)
          key: [for (final mark in value) mark.toJson()],
      },
    });
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
