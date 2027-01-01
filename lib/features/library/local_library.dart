import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart' show ThemeMode;

import '../../app/porta_theme.dart' show PortaAccent, PortaLook;

import 'package:path_provider/path_provider.dart';

import '../files/file_details.dart';

class LibraryFile {
  const LibraryFile(this.reference, this.details);

  final Uri reference;
  final FileDetails details;

  static LibraryFile? decode(Object? value) {
    if (value is! Map<String, dynamic>) return null;
    final ref = value['reference'];
    final name = value['name'];
    if (ref is! String || name is! String) return null;
    final uri = Uri.tryParse(ref);
    if (uri == null || !['file', 'content'].contains(uri.scheme)) return null;
    return LibraryFile(
      uri,
      FileDetails(
        name: name,
        byteLength: value['size'] is int ? value['size'] as int : null,
        mimeType: value['mime'] is String ? value['mime'] as String : null,
      ),
    );
  }

  Map<String, Object?> toJson() => {
    'reference': reference.toString(),
    'name': details.name,
    'size': details.byteLength,
    'mime': details.mimeType,
  };
}

class LocalLibrary extends ChangeNotifier {
  LocalLibrary({
    Future<File> Function()? locate,
    bool? onboarded,
    this._retainGrant,
    this._pruneGrants,
  }) : _locate = locate,
       _state = _LibrarySnapshot(onboarded: onboarded ?? locate == null);

  LocalLibrary.persistent({
    required Future<bool> Function(Uri) retainGrant,
    required Future<void> Function(Set<Uri>) pruneGrants,
  }) : this(
         locate: _storageFile,
         retainGrant: retainGrant,
         pruneGrants: pruneGrants,
       );

  static const _maxBytes = 4 * 1024 * 1024;
  static const _maxRecent = 40;
  static const _maxFavorites = 100;

  /// Files in one collection, which also serves as an album in Gallery.
  static const _maxMembers = 500;
  static const _maxCollections = 30;
  final Future<File> Function()? _locate;
  final Future<bool> Function(Uri)? _retainGrant;
  final Future<void> Function(Set<Uri>)? _pruneGrants;
  Future<void> _pendingUpdate = Future.value();
  _LibrarySnapshot _state;
  bool _loadFailed = false;
  bool _storageUnavailable = false;
  bool _reconcilePending = false;
  bool _cleanupFailed = false;

  bool get onboarded => _state.onboarded;

  /// Whether the person answered "Not now" to PORTA's own question about
  /// All files access, so it is not asked again at every start.
  bool get storagePromptDeclined => _state.storagePromptDeclined;
  bool get rememberRecent => _state.rememberRecent;
  bool get storageUnavailable => _storageUnavailable;
  bool get grantCleanupFailed => _cleanupFailed;
  ThemeMode get mode => _state.mode;
  PortaLook get look => (accent: _state.accent, black: _state.black);
  List<LibraryFile> get recent => List.unmodifiable(_state.recent);
  List<LibraryFile> get favorites => List.unmodifiable(_state.favorites);
  List<String> get collections => List.unmodifiable(_state.collections.keys);
  List<LibraryFile> members(String name) =>
      List.unmodifiable(_state.collections[name] ?? const []);
  List<LibraryFile> get knownFiles =>
      {for (final file in _state.files) file.reference: file}.values.toList();

  static Future<File> _storageFile() async {
    final support = await getApplicationSupportDirectory();
    return File.fromUri(support.uri.resolve('porta-library-v1.json'));
  }

  Future<void> load() async {
    final locate = _locate;
    if (locate == null) return;
    try {
      final file = await locate();
      final data = await _readSnapshot(file);
      final snapshot = _LibrarySnapshot(
        onboarded: data['onboarded'] == true,
        storagePromptDeclined: data['storagePromptDeclined'] == true,
        rememberRecent: data['rememberRecent'] != false,
        mode: ThemeMode.values.asNameMap()[data['theme']] ?? ThemeMode.system,
        accent:
            PortaAccent.values.asNameMap()[data['accent']] ?? PortaAccent.ember,
        black: data['black'] == true,
        recent: _entries(data['recent'], _maxRecent),
        favorites: _entries(data['favorites'], _maxFavorites),
      );
      final collections = data['collections'];
      if (collections is Map<String, dynamic>) {
        for (final entry in collections.entries.take(_maxCollections)) {
          snapshot.collections[entry.key] = _entries(entry.value, _maxMembers);
        }
      }
      _state = snapshot;
      _loadFailed = false;
      _storageUnavailable = false;
    } on Exception {
      _loadFailed = true;
      _storageUnavailable = true;
    }
  }

  Future<Map<String, dynamic>> _readSnapshot(File file) async {
    final RandomAccessFile handle;
    try {
      handle = await file.open();
    } on PathNotFoundException {
      return {};
    }
    try {
      final bytes = await handle.read(_maxBytes + 1);
      if (bytes.length > _maxBytes) throw const FormatException();
      final data = jsonDecode(utf8.decode(bytes));
      if (data is! Map<String, dynamic>) throw const FormatException();
      return data;
    } finally {
      await handle.close();
    }
  }

  List<LibraryFile> _entries(Object? source, int limit) => source is List
      ? source
            .take(limit)
            .map(LibraryFile.decode)
            .whereType<LibraryFile>()
            .toList()
      : [];

  Future<void> reconcileGrants() => _enqueue(() async {
    if (_loadFailed) return;
    try {
      await _reconcileGrants();
    } finally {
      notifyListeners();
    }
  });

  Future<void> finishOnboarding() => _update((next) => next.onboarded = true);

  Future<void> setStoragePromptDeclined(bool value) =>
      _update((next) => next.storagePromptDeclined = value);

  Future<void> changeTheme(ThemeMode value) =>
      _update((next) => next.mode = value);

  Future<void> changeAccent(PortaAccent value) =>
      _update((next) => next.accent = value);

  Future<void> changeBlack(bool value) => _update((next) => next.black = value);

  Future<void> record(LibraryFile file) => _update((next) async {
    if (!next.rememberRecent) return;
    await _retain(file.reference);
    next.recent.removeWhere((entry) => entry.reference == file.reference);
    next.recent.insert(0, file);
    if (next.recent.length > _maxRecent) next.recent.removeLast();
  });

  Future<void> _retain(Uri reference) async {
    final retainGrant = _retainGrant;
    if (retainGrant == null || reference.scheme != 'content') return;
    try {
      if (!await retainGrant(reference)) throw LibraryFailure.retain;
      // Partial grant acquisition or a failed write may leave an unused grant.
      _reconcilePending = true;
    } on Exception {
      throw LibraryFailure.retain;
    }
  }

  bool isFavorite(LibraryFile file) =>
      _state.favorites.any((item) => item.reference == file.reference);

  Future<void> toggleFavorite(LibraryFile file) => _update((next) {
    _toggleReference(next.favorites, file, newestFirst: true);
  });

  Future<void> removeRecent(Uri reference) => _update((next) {
    next.recent.removeWhere((file) => file.reference == reference);
  });

  Future<void> setMembership(
    List<LibraryFile> files, {
    String? collection,
    required bool include,
  }) => _update((next) async {
    final target = collection == null
        ? next.favorites
        : next.collections[collection];
    if (target == null) throw const LibraryLimit();
    final unique = {for (final file in files) file.reference: file};
    if (!include) {
      target.removeWhere((file) => unique.containsKey(file.reference));
      return;
    }
    final existing = target.map((file) => file.reference).toSet();
    final additions = unique.values
        .where((file) => !existing.contains(file.reference))
        .toList();
    final limit = collection == null ? _maxFavorites : _maxMembers;
    if (target.length + additions.length > limit) {
      throw const LibraryLimit();
    }
    for (final file in additions) {
      if (!_state.contentReferences.contains(file.reference)) {
        await _retain(file.reference);
      }
    }
    target.addAll(additions);
  });

  Future<void> clearRecent({bool? remember}) => _update((next) {
    if (remember != null) next.rememberRecent = remember;
    // Enabling history must not erase the entries that are already kept.
    if (remember != true) next.recent.clear();
  });

  Future<void> createCollection(String name) => _update((next) {
    final trimmed = name.trim();
    if (trimmed.isEmpty ||
        trimmed.length > 60 ||
        next.collections.containsKey(trimmed) ||
        next.collections.length >= _maxCollections) {
      throw const LibraryLimit();
    }
    next.collections[trimmed] = [];
  });

  Future<void> deleteCollection(String name) => _update((next) {
    next.collections.remove(name);
  });

  /// Renames a collection, keeping its files and its position in the list.
  Future<void> renameCollection(String name, String newName) => _update((next) {
    final trimmed = newName.trim();
    final files = next.collections[name];
    if (files == null) throw const LibraryLimit();
    if (trimmed == name) return;
    if (trimmed.isEmpty ||
        trimmed.length > 60 ||
        next.collections.containsKey(trimmed)) {
      throw const LibraryLimit();
    }
    final renamed = <String, List<LibraryFile>>{
      for (final entry in next.collections.entries)
        if (entry.key == name) trimmed: entry.value else entry.key: entry.value,
    };
    next.collections
      ..clear()
      ..addAll(renamed);
  });

  /// Points every saved copy of [from] at [to], after the file was renamed or
  /// moved by PORTA. Favorites, collections and Recent keep their order.
  Future<void> replaceReference(Uri from, LibraryFile to) =>
      _update((next) async {
        if (to.reference.scheme == 'content' &&
            !_state.contentReferences.contains(to.reference)) {
          await _retain(to.reference);
        }
        void swap(List<LibraryFile> files) {
          final seen = <Uri>{};
          for (var i = 0; i < files.length; i++) {
            if (files[i].reference == from) files[i] = to;
          }
          files.removeWhere((file) => !seen.add(file.reference));
        }

        swap(next.recent);
        swap(next.favorites);
        next.collections.values.forEach(swap);
      });

  /// Forgets [reference] everywhere in the library, after the file was
  /// deleted by PORTA.
  Future<void> removeReference(Uri reference) => _update((next) {
    bool gone(LibraryFile file) => file.reference == reference;
    next.recent.removeWhere(gone);
    next.favorites.removeWhere(gone);
    for (final files in next.collections.values) {
      files.removeWhere(gone);
    }
  });

  Future<void> toggleMember(String name, LibraryFile file) => _update((next) {
    final files = next.collections[name];
    if (files != null) _toggleReference(files, file, limit: _maxMembers);
  });

  void _toggleReference(
    List<LibraryFile> files,
    LibraryFile file, {
    bool newestFirst = false,
    int limit = _maxFavorites,
  }) {
    final index = files.indexWhere((item) => item.reference == file.reference);
    if (index >= 0) {
      files.removeAt(index);
      return;
    }
    if (files.length >= limit) throw const LibraryLimit();
    if (_pruneGrants != null &&
        file.reference.scheme == 'content' &&
        !_state.contentReferences.contains(file.reference)) {
      // A stale menu cannot save a document whose last reference was removed.
      throw LibraryFailure.reselect;
    }
    files.insert(newestFirst ? 0 : files.length, file);
  }

  Future<void> _update(
    FutureOr<void> Function(_LibrarySnapshot) change,
  ) => _enqueue(() async {
    if (_loadFailed) {
      await load();
      if (_loadFailed) throw LibraryFailure.save;
    }
    final next = _state.copy();
    await change(next);
    try {
      await _saveSnapshot(next);
    } on Exception {
      _storageUnavailable = true;
      notifyListeners();
      throw LibraryFailure.save;
    }

    // The state used by both widgets and grant reconciliation is durable now.
    _reconcilePending |= !next.contentReferences.containsAll(
      _state.contentReferences,
    );
    _state = next;
    _storageUnavailable = false;
    try {
      if (_reconcilePending) await _reconcileGrants();
    } finally {
      notifyListeners();
    }
  });

  Future<void> _enqueue(Future<void> Function() operation) {
    final update = _pendingUpdate.then((_) => operation());
    // Report this operation's failure to its caller and keep the queue usable.
    _pendingUpdate = update.then<void>(
      (_) {},
      onError: (Object error, StackTrace stack) {},
    );
    return update;
  }

  Future<void> _reconcileGrants() async {
    try {
      await _pruneGrants?.call(_state.contentReferences);
      _reconcilePending = false;
      _cleanupFailed = false;
    } on Exception {
      _reconcilePending = true;
      _cleanupFailed = true;
      throw LibraryFailure.cleanup;
    }
  }

  Future<void> _saveSnapshot(_LibrarySnapshot snapshot) async {
    final locate = _locate;
    if (locate == null) return;
    final json = jsonEncode(snapshot.toJson());
    if (utf8.encode(json).length > _maxBytes) throw const FormatException();
    final file = await locate();
    await file.parent.create(recursive: true);
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(json, flush: true);
    await temp.rename(file.path);
  }
}

class _LibrarySnapshot {
  _LibrarySnapshot({
    required this.onboarded,
    this.storagePromptDeclined = false,
    this.rememberRecent = true,
    this.mode = ThemeMode.system,
    this.accent = PortaAccent.ember,
    this.black = false,
    List<LibraryFile>? recent,
    List<LibraryFile>? favorites,
    Map<String, List<LibraryFile>>? collections,
  }) : recent = recent ?? [],
       favorites = favorites ?? [],
       collections = collections ?? {};

  bool onboarded;
  bool storagePromptDeclined;
  bool rememberRecent;
  ThemeMode mode;
  PortaAccent accent;
  bool black;
  final List<LibraryFile> recent;
  final List<LibraryFile> favorites;
  final Map<String, List<LibraryFile>> collections;

  Iterable<LibraryFile> get files sync* {
    yield* recent;
    yield* favorites;
    for (final entries in collections.values) {
      yield* entries;
    }
  }

  Set<Uri> get contentReferences => {
    for (final file in files)
      if (file.reference.scheme == 'content') file.reference,
  };

  _LibrarySnapshot copy() => _LibrarySnapshot(
    onboarded: onboarded,
    storagePromptDeclined: storagePromptDeclined,
    rememberRecent: rememberRecent,
    mode: mode,
    accent: accent,
    black: black,
    recent: [...recent],
    favorites: [...favorites],
    collections: collections.map(
      (name, entries) => MapEntry(name, [...entries]),
    ),
  );

  Map<String, Object?> toJson() => {
    'onboarded': onboarded,
    'storagePromptDeclined': storagePromptDeclined,
    'rememberRecent': rememberRecent,
    'theme': mode.name,
    'accent': accent.name,
    'black': black,
    'recent': recent.map((entry) => entry.toJson()).toList(),
    'favorites': favorites.map((entry) => entry.toJson()).toList(),
    'collections': collections.map(
      (name, files) =>
          MapEntry(name, files.map((entry) => entry.toJson()).toList()),
    ),
  };
}

enum LibraryFailure implements Exception {
  save('Couldn’t save your library changes. Try again.'),
  retain('PORTA couldn’t save access to this file for later.'),
  reselect('Choose this file again before adding it to your library.'),
  cleanup(
    'Library changes were saved. PORTA couldn’t remove some old file access and will retry.',
  );

  const LibraryFailure(this.message);
  final String message;
}

class LibraryLimit implements Exception {
  const LibraryLimit();
}
