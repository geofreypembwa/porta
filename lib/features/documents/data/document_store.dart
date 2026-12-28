import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../../audio/data/json_file.dart';
import '../domain/document_item.dart';

/// What happens when a document with a saved position opens again.
enum ResumeMode {
  ask('Ask'),
  automatic('Resume automatically'),
  beginning('Always start from the beginning');

  const ResumeMode(this.label);
  final String label;
}

/// How pages move in a viewer. The choice is kept for each file type.
enum PagingMode {
  continuous('Continuous'),
  page('Page by page');

  const PagingMode(this.label);
  final String label;
}

/// How PDF pages are tinted while reading. It only changes how pages are
/// drawn on screen; the file is never touched.
enum PageTone {
  original('Original'),
  warm('Warm'),
  dim('Dim'),
  night('Night');

  const PageTone(this.label);
  final String label;
}

/// Documents' own data: reading history, saved positions, bookmarks, list
/// preferences and when each document was first found. Favorites and
/// collections stay in PORTA's shared library.
///
/// Everything is kept in two bounded JSON files in app-private storage, so
/// nothing reaches other apps or backups. Document contents and passwords are
/// never stored here.
class DocumentStore extends ChangeNotifier {
  DocumentStore({this._data, this._catalog, this.catalogDelay = Duration.zero});

  factory DocumentStore.persistent() {
    Future<File> Function() locate(String name) => () async {
      final support = await getApplicationSupportDirectory();
      return File.fromUri(support.uri.resolve(name));
    };
    return DocumentStore(
      data: JsonFile(locate('porta-documents-v1.json'), maxBytes: 4 << 20),
      catalog: JsonFile(
        locate('porta-documents-catalog-v1.json'),
        maxBytes: 8 << 20,
      ),
      catalogDelay: const Duration(seconds: 3),
    );
  }

  static const maxHistory = 200;
  static const maxPositions = 500;
  static const maxBookmarksPerDocument = 200;
  static const maxBookmarkedDocuments = 300;
  static const maxSeen = 60000;

  final JsonFile? _data;
  final JsonFile? _catalog;
  final Duration catalogDelay;
  Timer? _catalogTimer;
  bool _disposed = false;

  bool rememberHistory = true;
  bool savePositions = true;
  ResumeMode resume = ResumeMode.ask;
  bool pagesHorizontal = false;
  bool gridView = false;

  /// Paging choice for each file type: `pdf`, `word` or `slides`.
  /// PDF starts continuous; Word and slides start page by page.
  static const pagingTypes = ['pdf', 'word', 'slides'];
  final _paging = <String, PagingMode>{};

  /// Page tone for each file type: `pdf`, `word` or `slides`.
  final _tones = <String, PageTone>{};

  PagingMode pagingFor(String type) =>
      _paging[type] ??
      (type == 'pdf' ? PagingMode.continuous : PagingMode.page);

  PageTone toneFor(String type) => _tones[type] ?? PageTone.original;

  /// The PDF page tone, under the plain name it had before tones were saved
  /// for each file type.
  PageTone get pageTone => toneFor('pdf');
  set pageTone(PageTone value) => _tones['pdf'] = value;

  /// Grid or list for the folders in Explore.
  bool folderGrid = false;

  /// Whether lists show a picture of each document's first page or lines.
  bool previews = true;

  /// Whether the All tab opens with a Resume reading card. Home already
  /// resumes across audio, video and documents, so it starts off.
  bool resumeCard = true;

  /// The documents among Home's Continue cards.
  bool continueHome = true;

  /// Whether the screen stays lit while a document is open.
  bool keepScreenOn = true;

  /// How large text is in the reader views (PDF reader, Word reader).
  /// 1 is the normal size; [minReaderScale] to [maxReaderScale] are allowed.
  double readerScale = 1;
  static const minReaderScale = 0.8;
  static const maxReaderScale = 2.4;
  bool storageFailed = false;

  final _sorts = <String, (String, bool)>{};
  List<OpenedDocument> _history = [];
  final _positions = <String, ReadingPosition>{};
  final _bookmarks = <String, List<DocumentBookmark>>{};
  final _seen = <String, int>{};
  final _folders = <String>[];

  /// Folders added on desktop. Android uses the device index instead.
  List<String> get folders => List.unmodifiable(_folders);

  Future<void> addFolder(String path) {
    if (_folders.contains(path)) return Future.value();
    _folders.add(path);
    return _save();
  }

  Future<void> removeFolder(String path) {
    _folders.remove(path);
    return _save();
  }

  /// Whether a document is in PORTA's bin. Its place and history are kept for
  /// Restore, but no list shows it meanwhile.
  bool Function(Uri reference) isAway = (_) => false;

  List<OpenedDocument> get history => List.unmodifiable([
    for (final entry in _history)
      if (!isAway(entry.reference)) entry,
  ]);
  int get positionCount => _positions.length;
  int get bookmarkCount =>
      _bookmarks.values.fold(0, (total, list) => total + list.length);

  Future<void> load() async {
    try {
      final data = await _data?.read() ?? const <String, dynamic>{};
      rememberHistory = data['history'] != false;
      savePositions = data['positions'] != false;
      resume = ResumeMode.values.asNameMap()[data['resume']] ?? ResumeMode.ask;
      pageTone = PageTone.values.asNameMap()[data['tone']] ?? PageTone.original;
      if (data['tones'] case final Map<String, dynamic> tones) {
        for (final type in pagingTypes) {
          final tone = PageTone.values.asNameMap()[tones[type]];
          if (tone != null) _tones[type] = tone;
        }
      }
      pagesHorizontal = data['horizontal'] == true;
      gridView = data['grid'] == true;
      if (data['paging'] case final Map<String, dynamic> paging) {
        for (final type in pagingTypes) {
          final mode = PagingMode.values.asNameMap()[paging[type]];
          if (mode != null) _paging[type] = mode;
        }
      }
      folderGrid = data['folderGrid'] == true;
      previews = data['previews'] != false;
      // A new name: the older, off-by-default setting was saved for everyone.
      resumeCard = data['continueRow'] != false;
      continueHome = data['continueHome'] != false;
      keepScreenOn = data['keepScreenOn'] != false;
      readerScale = switch (data['reader']) {
        final num value when value.isFinite => value.toDouble().clamp(
          minReaderScale,
          maxReaderScale,
        ),
        _ => 1,
      };
      if (data['sorts'] case final Map<String, dynamic> sorts) {
        for (final MapEntry(:key, :value) in sorts.entries) {
          if (key.length <= 80 &&
              value is List &&
              value.length == 2 &&
              value[0] is String &&
              value[1] is bool) {
            _sorts[key] = (value[0] as String, value[1] as bool);
          }
        }
      }
      if (data['folders'] case final List<dynamic> folders) {
        _folders.addAll(
          folders.whereType<String>().where((f) => f.length <= 4096).take(50),
        );
      }
      if (data['opened'] case final List<dynamic> opened) {
        _history = [
          for (final entry in opened.take(maxHistory))
            ?OpenedDocument.fromJson(entry),
        ];
      }
      if (data['saved'] case final Map<String, dynamic> saved) {
        for (final MapEntry(:key, :value) in saved.entries.take(maxPositions)) {
          final position = ReadingPosition.fromJson(value);
          if (position != null && Uri.tryParse(key) != null) {
            _positions[key] = position;
          }
        }
      }
      if (data['bookmarks'] case final Map<String, dynamic> bookmarks) {
        for (final MapEntry(:key, :value) in bookmarks.entries.take(
          maxBookmarkedDocuments,
        )) {
          if (value is! List) continue;
          final list = [
            for (final entry in value.take(maxBookmarksPerDocument))
              ?DocumentBookmark.fromJson(entry),
          ];
          if (list.isNotEmpty) _bookmarks[key] = list;
        }
      }
      final catalog = await _catalog?.read() ?? const <String, dynamic>{};
      if (catalog['seen'] case final Map<String, dynamic> seen) {
        for (final MapEntry(:key, :value) in seen.entries.take(maxSeen)) {
          if (value is int) _seen[key] = value;
        }
      }
    } on Exception {
      // Damaged or unreadable data: start with defaults and keep the file
      // untouched until something is saved.
      storageFailed = true;
    }
    _notify();
  }

  // Sorting -----------------------------------------------------------------

  /// The saved sort for a list, such as `library:pdf` or `explore`.
  (String, bool)? sortFor(String context) => _sorts[context];

  Future<void> setSort(String context, String field, bool descending) {
    _sorts[context] = (field, descending);
    return _save();
  }

  // History -----------------------------------------------------------------

  Future<void> recordOpened(Uri reference, String name, {int? byteLength}) {
    if (!rememberHistory) return Future.value();
    _history
      ..removeWhere((entry) => entry.reference == reference)
      ..insert(
        0,
        OpenedDocument(reference, name, DateTime.now(), byteLength: byteLength),
      );
    if (_history.length > maxHistory) _history.length = maxHistory;
    return _save();
  }

  Future<void> removeOpened(Uri reference) {
    _history.removeWhere((entry) => entry.reference == reference);
    return _save();
  }

  Future<void> clearHistory() {
    _history.clear();
    return _save();
  }

  Future<void> setRememberHistory(bool value) {
    rememberHistory = value;
    if (!value) _history.clear();
    return _save();
  }

  // Positions ---------------------------------------------------------------

  ReadingPosition? position(Uri reference) => _positions[reference.toString()];

  /// Documents with a position worth resuming, most recent first.
  List<(Uri, ReadingPosition)> get continueReading {
    final entries = [
      for (final MapEntry(:key, :value) in _positions.entries)
        if (value.meaningful && !isAway(Uri.parse(key)))
          (Uri.parse(key), value),
    ];
    entries.sort((a, b) => b.$2.updated.compareTo(a.$2.updated));
    return entries;
  }

  Future<void> savePosition(Uri reference, ReadingPosition position) {
    if (!savePositions) return Future.value();
    final key = reference.toString();
    final previous = _positions[key];
    if (previous != null &&
        previous.unit == position.unit &&
        previous.index == position.index &&
        previous.detail == position.detail &&
        previous.total == position.total) {
      return Future.value();
    }
    _positions.remove(key);
    _positions[key] = position;
    while (_positions.length > maxPositions) {
      _positions.remove(_positions.keys.first);
    }
    return _save();
  }

  /// Moves everything kept about a document to its new path after PORTA
  /// renamed or moved the file: reading position, bookmarks, Recently opened
  /// and the date it was first seen. [name] is the new file name.
  Future<void> replaceReference(Uri from, Uri to, {String? name}) {
    final oldKey = from.toString();
    final newKey = to.toString();
    final position = _positions.remove(oldKey);
    if (position != null) {
      _positions[newKey] = name == null ? position : position.withName(name);
    }
    final bookmarks = _bookmarks.remove(oldKey);
    if (bookmarks != null) _bookmarks[newKey] = bookmarks;
    final seen = _seen.remove(oldKey);
    if (seen != null) {
      _seen[newKey] = seen;
      _scheduleCatalog();
    }
    final kept = <OpenedDocument>[];
    final taken = <Uri>{};
    for (final entry in _history) {
      final moved = entry.reference == from
          ? OpenedDocument(
              to,
              name ?? entry.name,
              entry.opened,
              byteLength: entry.byteLength,
            )
          : entry;
      if (taken.add(moved.reference)) kept.add(moved);
    }
    _history = kept;
    return _save();
  }

  /// Forgets everything kept about a document that PORTA deleted.
  Future<void> forgetReference(Uri reference) {
    final key = reference.toString();
    _positions.remove(key);
    _bookmarks.remove(key);
    if (_seen.remove(key) != null) _scheduleCatalog();
    _history = [
      for (final entry in _history)
        if (entry.reference != reference) entry,
    ];
    return _save();
  }

  Future<void> clearPosition(Uri reference) {
    if (_positions.remove(reference.toString()) == null) return Future.value();
    return _save();
  }

  Future<void> clearPositions() {
    _positions.clear();
    return _save();
  }

  Future<void> setSavePositions(bool value) {
    savePositions = value;
    if (!value) _positions.clear();
    return _save();
  }

  Future<void> setResume(ResumeMode value) {
    resume = value;
    return _save();
  }

  Future<void> setPageTone(PageTone value) => setTone('pdf', value);

  /// Saves the page tone for one file type (`pdf`, `word` or `slides`).
  Future<void> setTone(String type, PageTone value) {
    if (!pagingTypes.contains(type)) return Future.value();
    _tones[type] = value;
    return _save();
  }

  Future<void> setReaderScale(double value) {
    readerScale = value.clamp(minReaderScale, maxReaderScale);
    return _save();
  }

  Future<void> setKeepScreenOn(bool value) {
    keepScreenOn = value;
    return _save();
  }

  Future<void> setResumeCard(bool value) {
    resumeCard = value;
    return _save();
  }

  Future<void> setContinueHome(bool value) {
    continueHome = value;
    return _save();
  }

  Future<void> setPreviews(bool value) {
    previews = value;
    return _save();
  }

  Future<void> setGridView(bool value) {
    gridView = value;
    return _save();
  }

  Future<void> setFolderGrid(bool value) {
    folderGrid = value;
    return _save();
  }

  Future<void> setPagesHorizontal(bool value) {
    pagesHorizontal = value;
    return _save();
  }

  /// Saves the paging choice for one file type (`pdf`, `word` or `slides`).
  Future<void> setPaging(String type, PagingMode mode) {
    if (!pagingTypes.contains(type)) return Future.value();
    _paging[type] = mode;
    return _save();
  }

  // Bookmarks ---------------------------------------------------------------

  List<DocumentBookmark> bookmarks(Uri reference) =>
      List.unmodifiable(_bookmarks[reference.toString()] ?? const []);

  Future<void> addBookmark(Uri reference, DocumentBookmark bookmark) {
    final key = reference.toString();
    final list = _bookmarks[key] ?? [];
    if (list.any((b) => b.unit == bookmark.unit && b.index == bookmark.index)) {
      return Future.value();
    }
    if (list.length >= maxBookmarksPerDocument) {
      throw StateError('Bookmark limit reached');
    }
    if (!_bookmarks.containsKey(key) &&
        _bookmarks.length >= maxBookmarkedDocuments) {
      _bookmarks.remove(_bookmarks.keys.first);
    }
    _bookmarks[key] = [...list, bookmark]
      ..sort((a, b) => a.index.compareTo(b.index));
    return _save();
  }

  Future<void> removeBookmark(Uri reference, DocumentBookmark bookmark) {
    final key = reference.toString();
    final list = _bookmarks[key];
    if (list == null) return Future.value();
    list.removeWhere(
      (b) => b.unit == bookmark.unit && b.index == bookmark.index,
    );
    if (list.isEmpty) _bookmarks.remove(key);
    return _save();
  }

  Future<void> clearBookmarks() {
    _bookmarks.clear();
    return _save();
  }

  // Discovery ---------------------------------------------------------------

  /// When PORTA first found [reference], or null for files never listed.
  DateTime? firstSeen(Uri reference) {
    final stamp = _seen[reference.toString()];
    return stamp == null ? null : DateTime.fromMillisecondsSinceEpoch(stamp);
  }

  /// Records the discovery time of new documents. Existing dates are never
  /// reset, so Recently added survives refreshes.
  void markSeen(Iterable<Uri> references) {
    final now = DateTime.now().millisecondsSinceEpoch;
    var added = false;
    for (final reference in references) {
      if (_seen.length >= maxSeen) break;
      if (_seen.putIfAbsent(reference.toString(), () => now) == now) {
        added = true;
      }
    }
    if (added) _scheduleCatalog();
  }

  // Persistence -------------------------------------------------------------

  Map<String, Object?> _toJson() => {
    'history': rememberHistory,
    'positions': savePositions,
    'resume': resume.name,
    'tone': pageTone.name,
    'tones': {
      for (final MapEntry(:key, :value) in _tones.entries) key: value.name,
    },
    'horizontal': pagesHorizontal,
    'paging': {
      for (final MapEntry(:key, :value) in _paging.entries) key: value.name,
    },
    'grid': gridView,
    'folderGrid': folderGrid,
    'previews': previews,
    'continueRow': resumeCard,
    'continueHome': continueHome,
    'keepScreenOn': keepScreenOn,
    'reader': readerScale,
    'folders': _folders,
    'sorts': {
      for (final MapEntry(:key, :value) in _sorts.entries)
        key: [value.$1, value.$2],
    },
    'opened': [for (final entry in _history) entry.toJson()],
    'saved': {
      for (final MapEntry(:key, :value) in _positions.entries)
        key: value.toJson(),
    },
    'bookmarks': {
      for (final MapEntry(:key, :value) in _bookmarks.entries)
        key: [for (final bookmark in value) bookmark.toJson()],
    },
  };

  Future<void> _save() async {
    _notify();
    final data = _data;
    if (data == null) return;
    try {
      await data.write(_toJson());
      if (storageFailed) {
        storageFailed = false;
        _notify();
      }
    } on Exception {
      storageFailed = true;
      _notify();
      rethrow;
    }
  }

  void _scheduleCatalog() {
    final catalog = _catalog;
    if (catalog == null) return;
    _catalogTimer?.cancel();
    _catalogTimer = Timer(catalogDelay, () {
      unawaited(
        catalog
            .write({'seen': Map<String, int>.of(_seen)})
            .catchError((Object _) {}),
      );
    });
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    final pending = _catalogTimer?.isActive ?? false;
    _catalogTimer?.cancel();
    final catalog = _catalog;
    if (catalog != null && pending) {
      unawaited(
        catalog
            .write({'seen': Map<String, int>.of(_seen)})
            .catchError((Object _) {}),
      );
    }
    super.dispose();
  }
}
