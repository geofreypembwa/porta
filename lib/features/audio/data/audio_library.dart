import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../device_library/device_library.dart';
import '../../files/file_details.dart';
import '../../library/local_library.dart';
import '../domain/audio_groups.dart';
import '../domain/audio_track.dart';
import '../domain/lyrics.dart';
import '../domain/tag_reader.dart';
import 'audio_store.dart';

/// Where the audio library comes from on this platform.
enum AudioLibrarySource {
  /// Android's shared-storage index (debug builds with All files access).
  deviceIndex,

  /// Folders the listener adds on desktop.
  musicFolders,
}

/// The local audio library: every known audio file with its tags.
///
/// Tracks come from PORTA's existing sources rather than a second scanner:
/// the Android device index, files saved in PORTA's library, and on desktop
/// the music folders the listener chooses. Tags are read lazily in the
/// background and cached in [AudioStore] by file size and modification time.
class AudioLibrary extends ChangeNotifier {
  AudioLibrary({
    required this.store,
    required this.library,
    this.device,
    AudioLibrarySource? source,
    this.readTags = _readFileTags,
    this.listFolder = _listMusicFolder,
  }) : source =
           source ??
           (device?.android == true
               ? AudioLibrarySource.deviceIndex
               : AudioLibrarySource.musicFolders);

  final AudioStore store;
  final LocalLibrary library;
  final DeviceLibrary? device;
  final AudioLibrarySource source;
  final Future<ParsedAudio> Function(String path, {bool artwork}) readTags;
  final Stream<AudioTrack> Function(String folder) listFolder;

  static const maxTracks = 20000;

  List<AudioTrack> _tracks = const [];
  final _byReference = <Uri, AudioTrack>{};
  bool _loading = false;
  bool _loaded = false;
  bool _reloadRequested = false;
  bool _disposed = false;
  bool _truncated = false;
  int _generation = 0;
  int _pendingTags = 0;
  final _artwork = _ArtworkCache(maxEntries: 48, maxBytes: 48 << 20);

  List<AudioTrack> get tracks => _tracks;
  bool get loading => _loading;
  bool get loaded => _loaded;

  /// True while tags are still being read for some tracks.
  bool get readingTags => _pendingTags > 0;
  int get pendingTags => _pendingTags;

  /// True when more audio exists than PORTA lists at once.
  bool get truncated => _truncated;

  AudioTrack? track(Uri reference) {
    final track = _byReference[reference];
    return track == null ? null : _shown(track);
  }

  /// [track] with any details edited in PORTA applied. The file's own tags
  /// stay in [_byReference].
  AudioTrack _shown(AudioTrack track) {
    final override = store.trackOverride(track.reference);
    return override == null
        ? track
        : track.withTags(track.tags.overriddenBy(override));
  }

  /// Applies edited details after they change.
  void refreshOverrides() => _publish();

  /// The tags read from the file itself, without PORTA edits.
  AudioTags fileTags(Uri reference) =>
      _byReference[reference]?.tags ?? AudioTags.empty;

  // Groupings are rebuilt only when the track list itself changes.
  List<AudioTrack>? _groupedFrom;
  List<AlbumGroup> _albums = const [];
  List<ArtistGroup> _artists = const [];
  List<GenreGroup> _genres = const [];
  List<AudioFolder> _folders = const [];

  void _group() {
    if (identical(_groupedFrom, _tracks)) return;
    _groupedFrom = _tracks;
    _albums = groupAlbums(_tracks);
    _artists = groupArtists(_tracks);
    _genres = groupGenres(_tracks);
    _folders = buildFolderTree(_tracks);
  }

  List<AlbumGroup> get albums {
    _group();
    return _albums;
  }

  List<ArtistGroup> get artists {
    _group();
    return _artists;
  }

  List<GenreGroup> get genres {
    _group();
    return _genres;
  }

  /// One root folder per storage volume, containing only audio folders.
  List<AudioFolder> get folders {
    _group();
    return _folders;
  }

  /// Case-insensitive partial match on title, filename, artist, album, album
  /// artist, genre, composer and folder.
  List<AudioTrack> search(String query, {Iterable<AudioTrack>? within}) {
    final terms = query.toLowerCase().split(RegExp(r'\s+'))
      ..removeWhere((term) => term.isEmpty);
    final source = within ?? _tracks;
    if (terms.isEmpty) return source.toList();
    return [
      for (final track in source)
        if (terms.every(_searchText(track).contains)) track,
    ];
  }

  static String _searchText(AudioTrack track) => [
    track.title,
    track.filename,
    track.tags.artist,
    track.tags.album,
    track.tags.albumArtist,
    track.tags.genre,
    track.tags.composer,
    track.folder,
  ].whereType<String>().join(' | ').toLowerCase();

  /// Returns the known version of [track], with its tags when available.
  AudioTrack resolve(AudioTrack track) =>
      _shown(_byReference[track.reference] ?? track);

  AudioTrack resolveFile(LibraryFile file) =>
      _shown(_byReference[file.reference] ?? AudioTrack.fromLibraryFile(file));

  /// Whether the Android index can currently provide the library.
  bool get deviceAccess => device?.access == DeviceAccess.granted;

  /// Loads the library once. Later calls return the existing result.
  Future<void> ensureLoaded() => _loaded ? Future.value() : reload();

  /// Rebuilds the track list from the sources. This re-reads PORTA's index
  /// and music folders; it does not rescan the whole device.
  Future<void> reload() async {
    if (_loading) {
      _reloadRequested = true;
      return;
    }
    _loading = true;
    _notify();
    try {
      do {
        _reloadRequested = false;
        await _load(++_generation);
      } while (_reloadRequested && !_disposed);
    } finally {
      _loading = false;
      _loaded = true;
      _notify();
    }
  }

  Future<void> _load(int generation) async {
    final found = <Uri, AudioTrack>{};
    var truncated = false;
    void add(AudioTrack track) {
      if (found.length >= maxTracks) {
        truncated = true;
        return;
      }
      found.putIfAbsent(track.reference, () => track);
    }

    try {
      switch (source) {
        case AudioLibrarySource.deviceIndex:
          await for (final track in _deviceTracks()) {
            add(track);
            if (truncated || generation != _generation) break;
          }
        case AudioLibrarySource.musicFolders:
          for (final folder in store.musicFolders) {
            await for (final track in listFolder(folder)) {
              add(track);
              if (truncated || generation != _generation) break;
            }
          }
      }
    } on Exception {
      // A source that fails keeps the tracks found so far.
    }
    // Audio saved in PORTA's own library, including Android picker grants.
    for (final file in library.knownFiles) {
      if (file.details.category == FileCategory.audio) {
        add(AudioTrack.fromLibraryFile(file));
      }
    }
    if (generation != _generation || _disposed) return;
    store.markSeen(found.keys);
    final tracks = [for (final track in found.values) _withCachedTags(track)];
    _tracks = List.unmodifiable(tracks.map(_shown));
    _byReference
      ..clear()
      ..addEntries(tracks.map((track) => MapEntry(track.reference, track)));
    _truncated = truncated;
    _notify();
    unawaited(_readMissingTags(generation));
  }

  Stream<AudioTrack> _deviceTracks() async* {
    final device = this.device;
    if (device == null || device.access != DeviceAccess.granted) return;
    var offset = 0;
    for (var pages = 0; pages < maxTracks ~/ 50; pages++) {
      final page = await device.page(
        query: '',
        kind: 'audio',
        volume: null,
        order: 'name',
        offset: offset,
      );
      for (final file in page.files) {
        yield AudioTrack(
          reference: file.file.reference,
          details: file.file.details,
          folder: file.parent,
          volume: file.volume,
          modified: file.modified,
        );
      }
      if (!page.hasMore || page.files.isEmpty) return;
      offset += page.files.length;
    }
  }

  AudioTrack _withCachedTags(AudioTrack track) {
    final entry = store.entry(track.reference);
    final tags = entry?.tags;
    if (entry == null || tags == null || entry.signature != _signature(track)) {
      return entry?.duration == null
          ? track
          : track.withTags(track.tags, duration: entry!.duration);
    }
    return track.withTags(tags, duration: entry.duration);
  }

  static String? _signature(AudioTrack track) {
    final size = track.details.byteLength;
    final modified = track.modified?.millisecondsSinceEpoch;
    if (size == null && modified == null) return null;
    return '$size:$modified';
  }

  /// Reads tags for tracks whose cached tags are missing or out of date.
  Future<void> _readMissingTags(int generation) async {
    final pending = [
      for (final track in _tracks)
        if (track.reference.scheme == 'file' &&
            store.entry(track.reference)?.signature != _signature(track))
          track,
    ];
    _pendingTags = pending.length;
    _notify();
    var sinceNotify = 0;
    for (final track in pending) {
      if (generation != _generation || _disposed) return;
      try {
        final parsed = await readTags(track.reference.toFilePath());
        final updated = track.withTags(parsed.tags, duration: parsed.duration);
        store.saveTags(
          track.reference,
          signature: _signature(track) ?? '',
          tags: parsed.tags,
          duration: parsed.duration,
        );
        _replace(updated);
      } on Exception {
        // An unreadable file keeps its filename. It is retried next time.
      }
      _pendingTags--;
      if (++sinceNotify >= 25 || _pendingTags == 0) {
        sinceNotify = 0;
        _publish();
      }
    }
    _pendingTags = 0;
    _publish();
  }

  void _replace(AudioTrack track) {
    _byReference[track.reference] = track;
  }

  void _publish() {
    _tracks = List.unmodifiable([
      for (final track in _tracks)
        _shown(_byReference[track.reference] ?? track),
    ]);
    _notify();
  }

  /// Records a duration the playback engine reported for [reference].
  void learnDuration(Uri reference, Duration duration) {
    if (duration <= Duration.zero) return;
    store.saveDuration(reference, duration);
    final track = _byReference[reference];
    if (track == null || track.duration == duration) return;
    _replace(track.withTags(track.tags, duration: duration));
    _publish();
  }

  /// Forgets cached tags and reads them again from the files.
  Future<void> rebuildMetadata() async {
    store.clearMetadata();
    _artwork.clear();
    await reload();
  }

  void clearArtworkCache() => _artwork.clear();

  /// Returns the embedded cover of [track], or null. Results are cached in a
  /// bounded in-memory cache.
  Future<Uint8List?> artwork(AudioTrack track) async {
    if (track.reference.scheme != 'file' || !track.tags.hasArtwork) {
      return null;
    }
    final key = track.reference;
    if (_artwork.contains(key)) return _artwork.get(key);
    try {
      final parsed = await readTags(key.toFilePath(), artwork: true);
      _artwork.put(key, parsed.artwork);
      return parsed.artwork;
    } on Exception {
      return null;
    }
  }

  /// Finds lyrics for [track]: a sibling `.lrc` file first, because it is
  /// usually synchronized, and then lyrics embedded in the tags.
  Future<Lyrics?> lyrics(AudioTrack track) async {
    if (track.reference.scheme == 'file') {
      final path = track.reference.toFilePath();
      final dot = path.lastIndexOf('.');
      final base = dot > 0 ? path.substring(0, dot) : path;
      for (final candidate in ['$base.lrc', '$base.LRC']) {
        final text = await readLyricsFile(candidate);
        if (text != null) {
          final parsed = parseLyrics(text);
          if (!parsed.isEmpty) return parsed;
        }
      }
    }
    final embedded = resolve(track).tags.lyrics;
    if (embedded == null) return null;
    final parsed = parseLyrics(embedded);
    return parsed.isEmpty ? null : parsed;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _artwork.clear();
    super.dispose();
  }
}

/// Reads a lyrics file of at most 512 KiB as UTF-8. Returns null when it is
/// missing, unreadable or too large.
Future<String?> readLyricsFile(String path) async {
  try {
    final file = File(path);
    if (!await file.exists() || await file.length() > 512 * 1024) return null;
    return await file.readAsString();
  } on FileSystemException {
    return null;
  } on FormatException {
    return null;
  }
}

Future<ParsedAudio> _readFileTags(String path, {bool artwork = false}) =>
    withFileTagSource(
      path,
      (source) => readAudioTags(source, artwork: artwork),
    );

/// Lists audio files below [folder] without following links.
Stream<AudioTrack> _listMusicFolder(String folder) async* {
  final directory = Directory(folder);
  if (!await directory.exists()) return;
  await for (final entity
      in directory
          .list(recursive: true, followLinks: false)
          .handleError(
            (Object _) {},
            test: (error) => error is FileSystemException,
          )) {
    if (entity is! File) continue;
    final name = entity.uri.pathSegments.lastOrNull ?? '';
    if (name.startsWith('.')) continue;
    final details = FileDetails(name: name);
    if (details.category != FileCategory.audio) continue;
    FileStat stat;
    try {
      stat = await entity.stat();
    } on FileSystemException {
      continue;
    }
    yield AudioTrack(
      reference: entity.absolute.uri,
      details: FileDetails(name: name, byteLength: stat.size),
      folder: entity.parent.path,
      volume: folder,
      modified: stat.modified,
    );
  }
}

class _ArtworkCache {
  _ArtworkCache({required this.maxEntries, required this.maxBytes});

  final int maxEntries;
  final int maxBytes;
  final _entries = <Uri, Uint8List?>{};
  int _bytes = 0;

  bool contains(Uri key) => _entries.containsKey(key);

  Uint8List? get(Uri key) {
    final value = _entries.remove(key);
    _entries[key] = value;
    return value;
  }

  void put(Uri key, Uint8List? value) {
    _bytes -= _entries.remove(key)?.length ?? 0;
    _entries[key] = value;
    _bytes += value?.length ?? 0;
    while (_entries.length > maxEntries || _bytes > maxBytes) {
      final oldest = _entries.keys.first;
      _bytes -= _entries.remove(oldest)?.length ?? 0;
    }
  }

  void clear() {
    _entries.clear();
    _bytes = 0;
  }
}
