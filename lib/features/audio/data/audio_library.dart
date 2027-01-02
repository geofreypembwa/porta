import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../device_library/still_on_device.dart';
import '../../bin/bin_files.dart';
import '../../device_library/device_library.dart';
import '../../files/file_details.dart';
import '../../library/local_library.dart';
import '../../media/clip_player.dart';
import '../../media/music_video.dart';
import '../../video/data/mp4_frame.dart';
import '../domain/audio_groups.dart';
import '../domain/audio_track.dart';
import '../domain/lyrics.dart';
import '../domain/lyrics_search.dart';
import '../domain/tag_reader.dart';
import 'audio_store.dart';
import 'lyrics_file.dart';

/// Where the audio library comes from on this platform.
enum AudioLibrarySource {
  /// Android's shared-storage index (when All files access is on).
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
    this.folderExists = _folderExists,
    this.canPlayAsSong = canBeSong,
    this.readLyrics = readLyricsFile,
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
  final Future<bool> Function(String folder) folderExists;

  /// Whether a video beside the songs has sound to play.
  final Future<bool> Function(String path) canPlayAsSong;

  /// Reads a lyrics file beside a song.
  final Future<String?> Function(String path) readLyrics;

  /// The answers for videos already looked at, by place and size.
  final _songs = <(Uri, int?), bool>{};

  static const maxTracks = 20000;

  List<AudioTrack> _tracks = const [];
  final _byReference = <Uri, AudioTrack>{};
  bool _loading = false;
  bool _loaded = false;
  bool _reloadRequested = false;
  bool _disposed = false;
  bool _truncated = false;
  List<String> _unavailableMusicFolders = const [];
  int _generation = 0;
  int _pendingTags = 0;
  final _artwork = _ArtworkCache(maxEntries: 48, maxBytes: 48 << 20);
  final _lyricsAvailable = <Uri, bool>{};
  final _lyricsRequested = <Uri>{};

  /// The lines of the lyrics file beside a song, as read for searching. Empty
  /// when there is none.
  final _fileLines = <Uri, List<String>>{};

  List<AudioTrack> get tracks => _tracks;
  bool get loading => _loading;
  bool get loaded => _loaded;

  /// True while tags are still being read for some tracks.
  bool get readingTags => _pendingTags > 0;
  int get pendingTags => _pendingTags;

  /// True when more audio exists than PORTA lists at once.
  bool get truncated => _truncated;

  /// Music roots that could not be read during the last refresh. Their saved
  /// setting is retained, so reconnecting a drive and refreshing restores it.
  List<String> get unavailableMusicFolders => _unavailableMusicFolders;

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

  /// Takes a song out of every list at once, after its file was moved to the
  /// bin or deleted, without waiting for a rescan.
  void removeNow(Uri reference) {
    _byReference.remove(reference);
    _tracks = [
      for (final track in _tracks)
        if (track.reference != reference) track,
    ];
    _publish();
  }

  /// Shows a renamed or moved song at its new place in every list at once.
  AudioTrack? moveNow(Uri from, Uri to) {
    final moved = _byReference.remove(from)?.movedTo(to);
    if (moved == null) return null;
    _byReference[to] = moved;
    _tracks = [
      for (final track in _tracks)
        if (track.reference == from) moved else track,
    ];
    _publish();
    return _shown(moved);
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
  List<AudioStorageFolderSection> _storageFolders = const [];
  List<DeviceVolume>? _storageFoldersVolumes;

  void _group() {
    final currentVolumes = device?.mountedVolumes;
    final tracksChanged = !identical(_groupedFrom, _tracks);
    final volumesChanged = !identical(_storageFoldersVolumes, currentVolumes);
    if (!tracksChanged && !volumesChanged) return;
    if (tracksChanged) {
      _groupedFrom = _tracks;
      // A music video without the tag a group needs stays in Tracks and Folders
      // instead of creating an "Unknown" group for every clip.
      _albums = groupAlbums([
        for (final track in _tracks)
          if (!track.isVideo || track.tags.album != null) track,
      ]);
      _artists = groupArtists([
        for (final track in _tracks)
          if (!track.isVideo || track.tags.artist != null) track,
      ]);
      _genres = groupGenres([
        for (final track in _tracks)
          if (!track.isVideo || track.tags.genre != null) track,
      ]);
      _folders = buildFolderTree(_tracks);
    }
    _storageFoldersVolumes = currentVolumes;
    _storageFolders = groupFoldersByStorage(
      _tracks,
      volumes: currentVolumes ?? const [],
    );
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

  /// Music-containing folders categorized by storage volume (Internal storage
  /// first, then SD card when available, then connected drives).
  List<AudioStorageFolderSection> get storageFolders {
    _group();
    return _storageFolders;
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

  /// The songs with a lyric line matching [query], each with that line. Only
  /// what is on the device is read. [cancelled] stops the search early.
  Future<List<(AudioTrack, String)>> searchLyrics(
    String query, {
    bool Function()? cancelled,
    int limit = 200,
  }) async {
    final found = <(AudioTrack, String)>[];
    if (!canSearchLyrics(query)) return found;
    for (final track in _tracks) {
      if (_disposed || (cancelled?.call() ?? false)) break;
      final line = matchingLyric(await _lyricLines(track), query);
      if (line != null) found.add((track, line));
      if (found.length >= limit) break;
    }
    return found;
  }

  /// The lines of the lyrics [lyrics] would show for [track].
  Future<Iterable<String>> _lyricLines(AudioTrack track) async {
    Iterable<String> lines(String? text) => text == null
        ? const []
        : parseLyrics(text).lines.map((line) => line.text);
    final chosen = store.lyricsSource(track.reference);
    for (final source in [?chosen, ...LyricsSource.values]) {
      final found = switch (source) {
        LyricsSource.added => lines(
          store.addedLyricsFor(track.reference)?.text,
        ),
        LyricsSource.file =>
          _fileLines[track.reference] ??
              (_fileLines[track.reference] = await _readLines(track)),
        LyricsSource.song => lines(resolve(track).tags.lyrics),
      };
      if (found.isNotEmpty) return found;
    }
    return const [];
  }

  Future<List<String>> _readLines(AudioTrack track) async {
    for (final candidate in _lyricsCandidates(track)) {
      final text = await readLyrics(candidate);
      if (text == null) continue;
      final lines = [for (final line in parseLyrics(text).lines) line.text];
      if (lines.isNotEmpty) return lines;
    }
    return const [];
  }

  /// Counts the lyrics written to files, so that whatever holds lines it has
  /// already read knows to read them again.
  int get lyricsRevision => _lyricsRevision;
  int _lyricsRevision = 0;

  /// A lyrics file now lies beside [track]: what was read before is stale.
  void lyricsFileSaved(AudioTrack track) {
    _fileLines.remove(track.reference);
    _lyricsAvailable[track.reference] = true;
    _lyricsRevision++;
    _notify();
  }

  /// The song file itself was rewritten with lyrics: reads its details again.
  Future<void> songRewritten(AudioTrack track) async {
    try {
      final parsed = await readTags(track.reference.toFilePath());
      final known = _byReference[track.reference] ?? track;
      _byReference[track.reference] = known.withTags(
        parsed.tags,
        duration: parsed.duration,
      );
    } on Exception {
      // The next scan reads it.
    }
    if (_disposed) return;
    _lyricsAvailable[track.reference] = true;
    _lyricsRevision++;
    _publish();
  }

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

  Future<bool> _isSong(AudioTrack track) async {
    if (!track.isVideo || !track.reference.isScheme('file')) return true;
    return _songs[(track.reference, track.details.byteLength)] ??=
        await canPlayAsSong(track.reference.toFilePath());
  }

  Future<void> _load(int generation) async {
    final found = <Uri, AudioTrack>{};
    final unavailableMusicFolders = <String>[];
    var truncated = false;
    var partial = false;
    void add(AudioTrack track) {
      if (store.isHidden(track.reference)) return;
      // Songs waiting in PORTA's bin are not part of the library, even when
      // "Include hidden files" lets the index see that folder.
      if (BinFiles.holds(track.reference)) return;
      // Only Android can play MIDI, so elsewhere it is not offered as a song.
      if (defaultTargetPlatform != TargetPlatform.android &&
          clipKindOf(track.details) == ClipKind.midi) {
        return;
      }
      if (found.length >= maxTracks) {
        truncated = true;
        return;
      }
      found.putIfAbsent(track.reference, () => track);
    }

    try {
      switch (source) {
        case AudioLibrarySource.deviceIndex:
          final audioFolders = <String>{};
          await for (final track in _deviceTracks(
            onPartial: () => partial = true,
          )) {
            add(track);
            if (track.folder case final folder?) audioFolders.add(folder);
            if (truncated || generation != _generation) break;
          }
          if (store.includeMusicVideos && audioFolders.isNotEmpty) {
            await for (final track in _deviceTracks(
              kind: 'videos',
              onPartial: () => partial = true,
            )) {
              if (besideSongs(track.folder, audioFolders) &&
                  await _isSong(track)) {
                add(track);
              }
              if (truncated || generation != _generation) break;
            }
          }
        case AudioLibrarySource.musicFolders:
          for (final folder in store.musicFolders) {
            if (!await folderExists(folder)) {
              unavailableMusicFolders.add(folder);
              continue;
            }
            try {
              await for (final track in listFolder(folder)) {
                if (!store.isMusicFolderExcluded(track.folder) &&
                    (!track.isVideo || store.includeMusicVideos) &&
                    await _isSong(track)) {
                  add(track);
                }
                if (truncated || generation != _generation) break;
              }
            } on FileSystemException {
              unavailableMusicFolders.add(folder);
            } on IOException {
              unavailableMusicFolders.add(folder);
            }
          }
      }
    } on Exception {
      // What was listed before stays, as during a scan.
      partial = true;
    }
    // While a scan runs the index holds only what it has reached. What was
    // listed before stays until the scan ends, unless its file has gone.
    if (partial) {
      for (final track in [..._byReference.values]) {
        if (generation != _generation || _disposed) return;
        if (!found.containsKey(track.reference) &&
            await stillOnDevice(
              track.reference,
              device?.excluded ?? const [],
            )) {
          add(track);
        }
      }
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
    _fileLines.clear();
    _tracks = List.unmodifiable(tracks.map(_shown));
    _byReference
      ..clear()
      ..addEntries(tracks.map((track) => MapEntry(track.reference, track)));
    _truncated = truncated;
    _unavailableMusicFolders = List.unmodifiable(unavailableMusicFolders);
    _notify();
    unawaited(_readMissingTags(generation));
  }

  Stream<AudioTrack> _deviceTracks({
    String kind = 'audio',
    required void Function() onPartial,
  }) async* {
    final device = this.device;
    if (device == null || device.access != DeviceAccess.granted) return;
    var offset = 0;
    for (var pages = 0; pages < maxTracks ~/ 50; pages++) {
      final page = await device.page(
        query: '',
        kind: kind,
        volume: null,
        order: 'name',
        offset: offset,
      );
      if (page.partial) onPartial();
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
        if (parsed.tags.lyrics case final lyrics?
            when lyrics.trim().isNotEmpty) {
          _lyricsAvailable[track.reference] = true;
        }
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
    _lyricsAvailable.clear();
    _lyricsRequested.clear();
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

  /// Whether [track] has lyrics, or null when a sibling file has not been
  /// checked yet. Added offline lyrics and embedded tags are known
  /// immediately.
  bool? hasLyrics(AudioTrack track) {
    if (store.hasAddedLyrics(track.reference)) return true;
    final embedded = resolve(track).tags.lyrics;
    if (embedded != null && embedded.trim().isNotEmpty) return true;
    return _lyricsAvailable[track.reference];
  }

  /// Checks sibling `.lrc` files for [tracks] that have no embedded lyrics.
  /// Results are cached for this session and published in small batches.
  Future<void> ensureLyricsFor(Iterable<AudioTrack> tracks) async {
    final pending = <AudioTrack>[];
    for (final track in tracks) {
      final reference = track.reference;
      if (_lyricsRequested.contains(reference) ||
          _lyricsAvailable.containsKey(reference)) {
        continue;
      }
      if (hasLyrics(track) case final known?) {
        _lyricsAvailable[reference] = known;
        continue;
      }
      if (reference.scheme != 'file') {
        _lyricsAvailable[reference] = false;
        continue;
      }
      _lyricsRequested.add(reference);
      pending.add(track);
    }
    if (pending.isEmpty) return;
    var sinceNotify = 0;
    for (final track in pending) {
      if (_disposed) return;
      final found = await _hasLyricsFile(track);
      _lyricsAvailable[track.reference] = found;
      _lyricsRequested.remove(track.reference);
      if (++sinceNotify >= 25) {
        sinceNotify = 0;
        _notify();
      }
    }
    _notify();
  }

  /// Every track with embedded lyrics or a readable sibling `.lrc` file.
  /// Pass [refresh] to check the files again in this session.
  Future<List<AudioTrack>> lyricsTracks({bool refresh = false}) async {
    if (refresh) {
      _lyricsAvailable.clear();
      _lyricsRequested.clear();
    }
    final result = <AudioTrack>[];
    var sinceNotify = 0;
    var changed = false;
    for (final track in _tracks) {
      final known = hasLyrics(track);
      final available = known ?? await _checkLyrics(track);
      if (known == null) changed = true;
      if (available) result.add(track);
      if (++sinceNotify >= 25) {
        sinceNotify = 0;
        if (changed) _notify();
      }
    }
    if (changed) _notify();
    return result;
  }

  Future<bool> _checkLyrics(AudioTrack track) async {
    final reference = track.reference;
    if (hasLyrics(track) case final known?) return known;
    _lyricsRequested.add(reference);
    final found = await _hasLyricsFile(track);
    _lyricsRequested.remove(reference);
    _lyricsAvailable[reference] = found;
    return found;
  }

  Future<bool> _hasLyricsFile(AudioTrack track) async {
    for (final candidate in _lyricsCandidates(track)) {
      final text = await readLyrics(candidate);
      if (text == null) continue;
      if (!parseLyrics(text).isEmpty) return true;
    }
    return false;
  }

  static Iterable<String> _lyricsCandidates(AudioTrack track) sync* {
    if (track.reference.scheme != 'file') return;
    final base = lyricsPathBase(track.reference.toFilePath());
    yield '$base.lrc';
    yield '$base.LRC';
  }

  /// The lyrics to show for [track]: the ones the listener chose, else those
  /// added in PORTA, the `.lrc` beside it, then the words inside the file.
  Future<Lyrics?> lyrics(AudioTrack track) async =>
      (await _shownLyrics(track))?.$2;

  /// Where what [lyrics] shows comes from.
  Future<LyricsSource?> lyricsShownFrom(AudioTrack track) async =>
      (await _shownLyrics(track))?.$1;

  Future<(LyricsSource, Lyrics)?> _shownLyrics(AudioTrack track) async {
    final chosen = store.lyricsSource(track.reference);
    for (final source in [?chosen, ...LyricsSource.values]) {
      final found = await lyricsFrom(track, source);
      if (found == null) continue;
      _lyricsAvailable[track.reference] = true;
      return (source, found);
    }
    return null;
  }

  /// What one source holds for [track], or null when it has nothing to show.
  Future<Lyrics?> lyricsFrom(AudioTrack track, LyricsSource source) async {
    Lyrics? parsed(String? text) {
      if (text == null) return null;
      final lyrics = parseLyrics(text);
      return lyrics.isEmpty ? null : lyrics;
    }

    switch (source) {
      case LyricsSource.added:
        return parsed(store.addedLyricsFor(track.reference)?.text);
      case LyricsSource.file:
        for (final candidate in _lyricsCandidates(track)) {
          final found = parsed(await readLyrics(candidate));
          if (found != null) return found;
        }
        return null;
      case LyricsSource.song:
        return parsed(resolve(track).tags.lyrics);
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _artwork.clear();
    _lyricsAvailable.clear();
    _lyricsRequested.clear();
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

Future<bool> _folderExists(String folder) => Directory(folder).exists();

/// Lists audio files and music videos below [folder] without following links.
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
    if (details.category != FileCategory.audio &&
        details.category != FileCategory.videos) {
      continue;
    }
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
