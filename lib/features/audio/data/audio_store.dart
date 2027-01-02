import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../../bin/bin_item.dart';
import '../../library/local_library.dart';
import '../domain/audio_track.dart';
import '../domain/equalizer.dart';
import '../domain/listening_recap.dart';
import '../domain/lyrics.dart';
import 'album_covers.dart';
import 'json_file.dart';

enum ReplayGainMode {
  off('no', 'Off'),
  track('track', 'Track'),
  album('album', 'Album');

  const ReplayGainMode(this.mpvValue, this.label);
  final String mpvValue;
  final String label;
}

class Playlist {
  Playlist({
    required this.id,
    required this.name,
    this.description = '',
    List<LibraryFile>? entries,
  }) : entries = entries ?? [];

  final String id;
  String name;
  String description;

  /// Ordered references. Playlists never copy or own the original files.
  final List<LibraryFile> entries;

  Playlist copy() => Playlist(
    id: id,
    name: name,
    description: description,
    entries: [...entries],
  );

  static Playlist? decode(Object? value) {
    if (value is! Map<String, dynamic>) return null;
    final id = value['id'];
    final name = value['name'];
    if (id is! String || name is! String || name.trim().isEmpty) return null;
    final entries = value['entries'];
    return Playlist(
      id: id,
      name: name,
      description: value['description'] is String
          ? value['description'] as String
          : '',
      entries: entries is List
          ? entries
                .take(AudioStore.maxPlaylistEntries)
                .map(LibraryFile.decode)
                .whereType<LibraryFile>()
                .toList()
          : [],
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    if (description.isNotEmpty) 'description': description,
    'entries': entries.map((entry) => entry.toJson()).toList(),
  };
}

class HistoryEntry {
  const HistoryEntry(this.file, this.playedAt);

  final LibraryFile file;
  final DateTime playedAt;
}

class Bookmark {
  const Bookmark(this.position, {this.label = ''});

  final Duration position;
  final String label;
}

class SavedLyrics {
  const SavedLyrics({required this.text, this.sourceName});

  final String text;
  final String? sourceName;

  static SavedLyrics? decode(Object? value) {
    if (value is! Map<String, dynamic>) return null;
    final text = value['text'];
    if (text is! String || text.trim().isEmpty) return null;
    if (text.length > AudioStore.maxAddedLyricsChars) return null;
    final name = value['name'];
    return SavedLyrics(
      text: text,
      sourceName: name is String && name.trim().isNotEmpty ? name.trim() : null,
    );
  }

  Map<String, Object?> toJson() => {
    'text': text,
    if (sourceName != null) 'name': sourceName,
  };
}

/// Per-track facts that PORTA learns over time.
class CatalogEntry {
  CatalogEntry({
    required this.seen,
    this.signature,
    this.tags,
    this.duration,
    this.plays = 0,
    this.lastPlayed,
  });

  /// When PORTA first discovered this file. Never reset by a library refresh.
  final DateTime seen;

  /// Size and modification time of the file when its tags were read.
  String? signature;
  AudioTags? tags;
  Duration? duration;
  int plays;
  DateTime? lastPlayed;

  static CatalogEntry? decode(Object? value) {
    if (value is! Map<String, dynamic>) return null;
    final seen = value['seen'];
    if (seen is! int) return null;
    return CatalogEntry(
      seen: DateTime.fromMillisecondsSinceEpoch(seen),
      signature: value['sig'] is String ? value['sig'] as String : null,
      tags: AudioTags.decode(value['tags']),
      duration: value['ms'] is int
          ? Duration(milliseconds: value['ms'] as int)
          : null,
      plays: value['plays'] is int ? value['plays'] as int : 0,
      lastPlayed: value['last'] is int
          ? DateTime.fromMillisecondsSinceEpoch(value['last'] as int)
          : null,
    );
  }

  Map<String, Object?> toJson() => {
    'seen': seen.millisecondsSinceEpoch,
    if (signature != null) 'sig': signature,
    if (tags != null) 'tags': tags!.toJson(),
    if (duration != null) 'ms': duration!.inMilliseconds,
    if (plays > 0) 'plays': plays,
    if (lastPlayed != null) 'last': lastPlayed!.millisecondsSinceEpoch,
  };
}

/// Local audio data: playlists, listening history, statistics, positions,
/// bookmarks, settings and the tag catalog.
///
/// Everything stays on the device. Clearing any of it never touches the
/// original files or PORTA's general Recent, Favorites and collections.
class AudioStore extends ChangeNotifier {
  AudioStore({
    this._data,
    this._catalog,
    this.catalogDelay,
    CoverFiles? coverFiles,
  }) : _coverFiles = coverFiles ?? MemoryCoverFiles();

  /// Stores data under the application support directory.
  factory AudioStore.persistent() {
    Future<File> Function() locate(String name) => () async {
      final support = await getApplicationSupportDirectory();
      return File.fromUri(support.uri.resolve(name));
    };
    return AudioStore(
      data: JsonFile(locate('porta-audio-v1.json'), maxBytes: 4 << 20),
      catalog: JsonFile(
        locate('porta-audio-catalog-v1.json'),
        maxBytes: 24 << 20,
      ),
      catalogDelay: const Duration(seconds: 3),
      coverFiles: DirectoryCoverFiles(
        () async => Directory.fromUri(
          (await getApplicationSupportDirectory()).uri.resolve('album-covers/'),
        ),
      ),
    );
  }

  static const maxPlaylists = 200;
  static const maxPlaylistEntries = 5000;
  static const maxHistory = 500;
  static const maxHiddenTracks = 2000;
  static const maxAlbumCovers = 500;
  static const maxCoverBytes = 8 << 20;
  static const maxPositions = 1000;
  static const maxBookmarks = 100;
  static const maxCatalog = 50000;
  static const maxAddedLyrics = 250;
  static const maxAddedLyricsChars = 512 * 1024;
  static const maxAddedLyricsTotalChars = 2 << 20;

  final JsonFile? _data;
  final JsonFile? _catalog;
  final Duration? catalogDelay;
  Timer? _catalogTimer;
  bool _disposed = false;

  final _playlists = <Playlist>[];
  final _history = <HistoryEntry>[];
  final _positions = <Uri, Duration>{};
  final _positionTimes = <Uri, int>{};
  final _bookmarks = <Uri, List<Bookmark>>{};
  final _entries = <Uri, CatalogEntry>{};
  final _musicFolders = <String>[];
  final _excludedMusicFolders = <String>[];
  final _hiddenTracks = <Uri, HiddenTrack>{};
  final _olderBin = <BinItem>[];
  final CoverFiles _coverFiles;

  /// Album key to the name of its chosen cover file.
  final _albumCovers = <String, String>{};
  final _coverReads = <String, Future<Uint8List?>>{};
  var _coverCounter = 0;

  bool _rememberHistory = true;
  bool _countStatistics = true;
  bool _includeMusicVideos = true;
  final _lyricsOffsets = <String, int>{};
  final _lyricsRates = <String, double>{};
  final _addedLyrics = <String, SavedLyrics>{};
  final _lyricsSources = <String, LyricsSource>{};
  final _overrides = <String, AudioTags>{};
  bool _resumePositions = true;
  bool _rememberQueue = true;
  bool _continueRow = true;
  bool _continueHome = true;
  bool _folderGrid = false;
  double _defaultSpeed = 1;
  int _skipBackSeconds = 10;
  int _skipForwardSeconds = 30;
  final _sorts = <String, (String, bool)>{};
  final _filters = <String, Map<String, Object?>>{};
  bool _compactList = false;
  bool _tallCover = false;
  double _lyricsScale = 1;
  bool _lyricsCentered = false;
  bool _lyricsSweep = true;
  bool _lyricsBlur = true;
  bool _lyricsFollow = true;
  bool _lyricsTapToSeek = true;
  double _lyricsSpacing = 1;
  AudioEffects _effects = const AudioEffects();
  ReplayGainMode _replayGain = ReplayGainMode.off;
  double _replayGainPreampDb = 0;
  int _crossfadeSeconds = 0;
  int _volumeBoost = 100;
  bool _gapless = true;
  final _recap = <String, RecapMonth>{};
  bool _mixWithOthers = false;
  bool _goOnAfterOtherSounds = true;

  /// True when the last read or write failed. The previous state is kept.
  bool storageFailed = false;

  List<Playlist> get playlists => List.unmodifiable(_playlists);
  Playlist? playlist(String id) =>
      _playlists.where((playlist) => playlist.id == id).firstOrNull;
  List<HistoryEntry> get history => List.unmodifiable(_history);
  bool get rememberHistory => _rememberHistory;

  /// Whether play counts (Most played) are kept. Separate from Recently
  /// played since Milestone 16.
  bool get countStatistics => _countStatistics;

  /// Whether videos in music folders are listed as music videos in Audio.
  bool get includeMusicVideos => _includeMusicVideos;

  /// The lyrics timing correction for [reference]; positive shows lines
  /// later.
  Duration lyricsOffset(Uri reference) =>
      Duration(milliseconds: _lyricsOffsets[reference.toString()] ?? 0);

  /// The whole timing correction for [reference]: the shift above and the
  /// stretch a two-point calibration can add.
  LyricsTiming lyricsTiming(Uri reference) => LyricsTiming(
    lyricsOffset(reference),
    _lyricsRates[reference.toString()] ?? 1,
  );

  /// Offline lyrics manually attached for [reference] in PORTA.
  SavedLyrics? addedLyricsFor(Uri reference) =>
      _addedLyrics[reference.toString()];

  bool hasAddedLyrics(Uri reference) =>
      _addedLyrics.containsKey(reference.toString());

  /// Which of the song's lyrics the listener chose to see; null for the usual
  /// order of [LyricsSource].
  LyricsSource? lyricsSource(Uri reference) =>
      _lyricsSources[reference.toString()];

  /// Whether [text] can be added without an older song's lyrics being dropped
  /// to make room.
  bool hasRoomForLyrics(String text) =>
      _addedLyrics.length < maxAddedLyrics &&
      _addedLyrics.values.fold<int>(text.length, (sum, item) {
            return sum + item.text.length;
          }) <=
          maxAddedLyricsTotalChars;

  /// Track details edited in PORTA. They are never written to the file.
  AudioTags? trackOverride(Uri reference) => _overrides[reference.toString()];
  int get overrideCount => _overrides.length;
  bool get resumePositions => _resumePositions;
  bool get rememberQueue => _rememberQueue;
  bool get continueRow => _continueRow;
  bool get continueHome => _continueHome;
  bool get folderGrid => _folderGrid;
  double get defaultSpeed => _defaultSpeed;
  Duration get skipBack => Duration(seconds: _skipBackSeconds);
  Duration get skipForward => Duration(seconds: _skipForwardSeconds);

  /// Whether the cover on Now Playing is stretched tall (to the top of the
  /// screen). One choice for every song: it is kept until it is turned off.
  bool get tallCover => _tallCover;
  List<String> get musicFolders => List.unmodifiable(_musicFolders);

  /// Subfolders excluded from desktop music-folder scans. The original files
  /// and their catalog entries are left alone; a later re-include can find
  /// them again on the next refresh.
  List<String> get excludedMusicFolders =>
      List.unmodifiable(_excludedMusicFolders);

  /// Tracks the listener hid from the Audio library, newest first. Hiding is
  /// PORTA-only: the file is untouched and it still plays from a playlist.
  List<HiddenTrack> get hiddenTracks =>
      List.unmodifiable(_hiddenTracks.values.toList().reversed);

  bool isHidden(Uri reference) => _hiddenTracks.containsKey(reference);

  /// Songs deleted by versions that kept a bin in Audio only. PORTA's shared
  /// bin takes them over at start-up, and then [clearOlderBin] drops them.
  List<BinItem> get olderBin => List.unmodifiable(_olderBin);

  Future<void> clearOlderBin() => _save(_olderBin.clear);

  /// Whether the listener chose a cover for the album with [albumKey].
  bool hasAlbumCover(String albumKey) => _albumCovers.containsKey(albumKey);

  /// The chosen cover of an album, or null to use the embedded one.
  Future<Uint8List?> albumCover(String albumKey) {
    final name = _albumCovers[albumKey];
    if (name == null) return Future.value();
    return _coverReads[name] ??= _coverFiles.read(name);
  }

  /// Uses [image] as the cover of an album. The image is copied into PORTA's
  /// private storage; the original file and the audio are untouched. Callers
  /// check that the bytes decode as an image.
  Future<void> setAlbumCover(String albumKey, Uint8List image) async {
    if (image.length > maxCoverBytes) {
      throw const AudioStoreLimit('Cover images must be 8 MB or smaller.');
    }
    if (!_albumCovers.containsKey(albumKey) &&
        _albumCovers.length >= maxAlbumCovers) {
      throw const AudioStoreLimit(
        'You have chosen as many album covers as PORTA can keep. '
        'Reset some to their embedded cover first.',
      );
    }
    final name =
        'cover-${DateTime.now().microsecondsSinceEpoch}-'
        '${_coverCounter++}.img';
    final previous = _albumCovers[albumKey];
    try {
      await _coverFiles.write(name, image);
    } on Exception {
      storageFailed = true;
      _notify();
      throw const AudioStoreFailure();
    }
    try {
      await _save(() => _albumCovers[albumKey] = name);
    } on AudioStoreFailure {
      await _coverFiles.delete(name);
      rethrow;
    }
    _coverReads[name] = Future.value(image);
    if (previous != null) await _forgetCover(previous);
  }

  /// Goes back to the cover embedded in the audio files.
  Future<void> clearAlbumCover(String albumKey) async {
    final name = _albumCovers[albumKey];
    if (name == null) return;
    await _save(() => _albumCovers.remove(albumKey));
    await _forgetCover(name);
  }

  Future<void> _forgetCover(String name) async {
    _coverReads.remove(name);
    await _coverFiles.delete(name);
  }

  /// The saved sort of one list, as (sort name, descending).
  (String, bool)? sortFor(String list) => _sorts[list];
  Map<String, Object?>? filterFor(String list) => _filters[list];

  /// Remembers a list's filters; an empty map forgets them.
  Future<void> setFilter(String list, Map<String, Object?> filter) => _save(() {
    if (filter.isEmpty) {
      _filters.remove(list);
    } else {
      _filters[list] = filter;
    }
  });
  bool get compactList => _compactList;
  double get lyricsScale => _lyricsScale;
  bool get lyricsCentered => _lyricsCentered;

  /// Whether a bright sweep runs across the current line as it is sung.
  bool get lyricsSweep => _lyricsSweep;

  /// Whether lines blur a little more the further they are from the current.
  bool get lyricsBlur => _lyricsBlur;

  /// Whether synced lyrics scroll along with the song.
  bool get lyricsFollow => _lyricsFollow;

  /// Whether tapping a synced line plays from it.
  bool get lyricsTapToSeek => _lyricsTapToSeek;

  /// Space between lines, 1 being the normal gap.
  double get lyricsSpacing => _lyricsSpacing;
  AudioEffects get effects => _effects;
  ReplayGainMode get replayGain => _replayGain;
  double get replayGainPreampDb => _replayGainPreampDb;
  int get crossfadeSeconds => _crossfadeSeconds;

  /// The volume boost in percent: 100 is the original level, up to
  /// [maxVolumeBoost].
  int get volumeBoost => _volumeBoost;

  /// Whether the next track is made ready before the current one ends, so
  /// albums that flow from one track into the next play without a pause.
  bool get gapless => _gapless;

  /// Years that have listening in the Recap, newest first.
  List<int> get recapYears {
    final years = <int>{
      for (final key in _recap.keys) ?int.tryParse(key.split('-').first),
    };
    return years.toList()..sort((a, b) => b.compareTo(a));
  }

  /// The listening of [year], month by month.
  RecapYear recapFor(int year) => RecapYear(year, _recap);

  /// Adds [time] listened to [track], and one play when [play], to this
  /// month's Recap. Does nothing while Count plays is off.
  void addListening(
    AudioTrack track,
    Duration time, {
    bool play = false,
    DateTime? now,
  }) {
    if (!_countStatistics || (time <= Duration.zero && !play)) return;
    final at = now ?? DateTime.now();
    final key = '${at.year}-${at.month.toString().padLeft(2, '0')}';
    _recap
        .putIfAbsent(key, RecapMonth.new)
        .add(
          track.reference.toString(),
          track.title,
          track.tags.artist ?? '',
          time.inMilliseconds,
          play,
        );
    if (_recap.length > 120) {
      final oldest = _recap.keys.reduce((a, b) => a.compareTo(b) <= 0 ? a : b);
      _recap.remove(oldest);
    }
    _scheduleCatalog();
  }

  /// Whether PORTA plays without taking audio focus, so other apps keep
  /// playing at the same time.
  bool get mixWithOthers => _mixWithOthers;

  /// True while music goes on by itself after another app's short sound.
  bool get goOnAfterOtherSounds => _goOnAfterOtherSounds;
  CatalogEntry? entry(Uri reference) => _entries[reference];
  Duration? position(Uri reference) => _positions[reference];
  List<Bookmark> bookmarks(Uri reference) =>
      List.unmodifiable(_bookmarks[reference] ?? const []);
  int get savedPositionCount => _positions.length;

  /// Saved positions of long recordings, oldest first.
  Map<Uri, Duration> get positions => Map.unmodifiable(_positions);

  /// When [reference]'s position was last saved, when known. Positions saved
  /// by older versions have no time.
  DateTime? positionSavedAt(Uri reference) {
    final stamp = _positionTimes[reference];
    return stamp == null ? null : DateTime.fromMillisecondsSinceEpoch(stamp);
  }

  Future<void> load() async {
    try {
      final data = await _data?.read() ?? const {};
      _decodeData(data);
      final catalog = await _catalog?.read() ?? const {};
      final entries = catalog['entries'];
      if (entries is Map<String, dynamic>) {
        for (final MapEntry(:key, :value) in entries.entries.take(maxCatalog)) {
          final reference = Uri.tryParse(key);
          final entry = CatalogEntry.decode(value);
          if (reference != null && entry != null) _entries[reference] = entry;
        }
      }
      _recap.clear();
      if (catalog['recap'] case final Map recap) {
        for (final MapEntry(:key, :value) in recap.entries.take(120)) {
          final month = RecapMonth.decode(value);
          if (key is String && month != null) _recap[key] = month;
        }
      }
      storageFailed = false;
    } on Exception {
      storageFailed = true;
    }
    _notify();
  }

  void _decodeData(Map<String, dynamic> data) {
    _rememberHistory = data['history'] != false;
    _resumePositions = data['resume'] != false;
    _rememberQueue = data['queue'] != false;
    _continueRow = data['continueRow'] != false;
    _continueHome = data['continueHome'] != false;
    _folderGrid = data['folderGrid'] == true;
    if (data['speed'] case final num speed when speed >= 0.25 && speed <= 4) {
      _defaultSpeed = speed.toDouble();
    }
    if (data['skipBack'] case final int seconds
        when seconds > 0 && seconds <= 600) {
      _skipBackSeconds = seconds;
    }
    _tallCover = data['tallCover'] == true;
    if (data['skipForward'] case final int seconds
        when seconds > 0 && seconds <= 600) {
      _skipForwardSeconds = seconds;
    }
    if (data['folders'] case final List folders) {
      _musicFolders
        ..clear()
        ..addAll(folders.whereType<String>().take(50));
    }
    if (data['excludedFolders'] case final List folders) {
      _excludedMusicFolders
        ..clear()
        ..addAll(folders.whereType<String>().take(200));
    }
    _albumCovers.clear();
    if (data['covers'] case final Map<String, dynamic> covers) {
      for (final MapEntry(:key, :value) in covers.entries.take(
        maxAlbumCovers,
      )) {
        if (value is String && RegExp(r'^cover-[\d-]+\.img$').hasMatch(value)) {
          _albumCovers[key] = value;
        }
      }
    }
    _hiddenTracks.clear();
    if (data['hidden'] case final List hidden) {
      for (final value in hidden.take(maxHiddenTracks)) {
        if (HiddenTrack.decode(value) case final track?) {
          _hiddenTracks[track.reference] = track;
        }
      }
    }
    _olderBin.clear();
    if (data['bin'] case final List binned) {
      for (final value in binned) {
        if (BinItem.decode(value) case final item?) _olderBin.add(item);
      }
    }
    // Fields added after the first release default safely when missing.
    _sorts.clear();
    if (data['sorts'] case final Map<String, dynamic> sorts) {
      for (final MapEntry(:key, :value) in sorts.entries.take(100)) {
        if (value is List && value.length == 2 && value[0] is String) {
          _sorts[key] = (value[0] as String, value[1] == true);
        }
      }
    }
    _filters.clear();
    if (data['filters'] case final Map<String, dynamic> filters) {
      for (final MapEntry(:key, :value) in filters.entries.take(100)) {
        if (value is Map<String, dynamic>) _filters[key] = value;
      }
    }
    _compactList = data['compact'] == true;
    // Older data used one switch for history and counts.
    _countStatistics = switch (data['stats']) {
      final bool value => value,
      _ => data['history'] != false,
    };
    _includeMusicVideos = data['musicVideos'] != false;
    _lyricsOffsets.clear();
    if (data['lyricsOffsets'] case final Map<String, dynamic> offsets) {
      for (final MapEntry(:key, :value) in offsets.entries.take(500)) {
        if (value is int && value.abs() <= 600000) _lyricsOffsets[key] = value;
      }
    }
    _lyricsRates.clear();
    if (data['lyricsRates'] case final Map<String, dynamic> rates) {
      for (final MapEntry(:key, :value) in rates.entries.take(500)) {
        if (value is num &&
            value >= LyricsTiming.minRate &&
            value <= LyricsTiming.maxRate) {
          _lyricsRates[key] = value.toDouble();
        }
      }
    }
    _lyricsSources.clear();
    if (data['lyricsSources'] case final Map<String, dynamic> sources) {
      for (final MapEntry(:key, :value) in sources.entries.take(500)) {
        final source = LyricsSource.values.asNameMap()[value];
        if (source != null) _lyricsSources[key] = source;
      }
    }
    _addedLyrics.clear();
    if (data['addedLyrics'] case final Map<String, dynamic> addedLyrics) {
      var totalChars = 0;
      for (final MapEntry(:key, :value) in addedLyrics.entries.take(
        maxAddedLyrics,
      )) {
        final decoded = SavedLyrics.decode(value);
        if (decoded == null) continue;
        if (totalChars + decoded.text.length > maxAddedLyricsTotalChars) break;
        totalChars += decoded.text.length;
        _addedLyrics[key] = decoded;
      }
    }
    _overrides.clear();
    if (data['overrides'] case final Map<String, dynamic> overrides) {
      for (final MapEntry(:key, :value) in overrides.entries.take(5000)) {
        final tags = AudioTags.decode(value);
        if (tags != null && !tags.isEmpty) _overrides[key] = tags;
      }
    }
    _lyricsScale = switch (data['lyricsScale']) {
      final num scale => scale.toDouble().clamp(0.8, 2.0),
      _ => 1,
    };
    _lyricsCentered = data['lyricsCentered'] == true;
    // These four are on unless the listener turned them off.
    _lyricsSweep = data['lyricsSweep'] != false;
    _lyricsBlur = data['lyricsBlur'] != false;
    _lyricsFollow = data['lyricsFollow'] != false;
    _lyricsTapToSeek = data['lyricsTapToSeek'] != false;
    _lyricsSpacing = switch (data['lyricsSpacing']) {
      final num spacing => spacing.toDouble().clamp(0.5, 2.0),
      _ => 1,
    };
    _effects = AudioEffects.decode(data['effects']);
    _replayGain =
        ReplayGainMode.values.asNameMap()[data['replayGain']] ??
        ReplayGainMode.off;
    _replayGainPreampDb = switch (data['replayGainPreamp']) {
      final num n => n.toDouble().clamp(-15.0, 15.0),
      _ => 0,
    };
    _crossfadeSeconds = switch (data['crossfade']) {
      final int s => s.clamp(0, 12),
      _ => 0,
    };
    _volumeBoost = switch (data['volumeBoost']) {
      final num n => n.round().clamp(100, maxVolumeBoost),
      _ => 100,
    };
    _gapless = data['gapless'] != false;
    _mixWithOthers = data['mixWithOthers'] == true;
    _goOnAfterOtherSounds = data['goOnAfterOtherSounds'] != false;
    if (data['playlists'] case final List playlists) {
      _playlists
        ..clear()
        ..addAll(
          playlists
              .take(maxPlaylists)
              .map(Playlist.decode)
              .whereType<Playlist>(),
        );
    }
    if (data['played'] case final List played) {
      _history.clear();
      for (final item in played.take(maxHistory)) {
        if (item is! Map<String, dynamic>) continue;
        final file = LibraryFile.decode(item);
        final at = item['at'];
        if (file != null && at is int) {
          _history.add(
            HistoryEntry(file, DateTime.fromMillisecondsSinceEpoch(at)),
          );
        }
      }
    }
    if (data['positions'] case final Map<String, dynamic> positions) {
      _positions.clear();
      for (final MapEntry(:key, :value) in positions.entries.take(
        maxPositions,
      )) {
        final reference = Uri.tryParse(key);
        if (reference != null && value is int && value > 0) {
          _positions[reference] = Duration(milliseconds: value);
        }
      }
      _positionTimes.clear();
      if (data['positionAt'] case final Map<String, dynamic> times) {
        for (final MapEntry(:key, :value) in times.entries) {
          final reference = Uri.tryParse(key);
          if (reference != null &&
              value is int &&
              _positions.containsKey(reference)) {
            _positionTimes[reference] = value;
          }
        }
      }
    }
    if (data['bookmarks'] case final Map<String, dynamic> bookmarks) {
      _bookmarks.clear();
      for (final MapEntry(:key, :value) in bookmarks.entries.take(
        maxPositions,
      )) {
        final reference = Uri.tryParse(key);
        if (reference == null || value is! List) continue;
        final marks = [
          for (final mark in value.take(maxBookmarks))
            if (mark is Map<String, dynamic> && mark['ms'] is int)
              Bookmark(
                Duration(milliseconds: mark['ms'] as int),
                label: mark['label'] is String ? mark['label'] as String : '',
              ),
        ];
        if (marks.isNotEmpty) _bookmarks[reference] = marks;
      }
    }
  }

  /// A detached snapshot. Mutable collections must be copied because a failed
  /// save decodes this map back into the live fields.
  Map<String, Object?> _encodeData() => {
    'history': _rememberHistory,
    'resume': _resumePositions,
    'queue': _rememberQueue,
    'continueRow': _continueRow,
    'continueHome': _continueHome,
    'folderGrid': _folderGrid,
    'speed': _defaultSpeed,
    'skipBack': _skipBackSeconds,
    'skipForward': _skipForwardSeconds,
    if (_tallCover) 'tallCover': true,
    'folders': [..._musicFolders],
    'excludedFolders': [..._excludedMusicFolders],
    if (_albumCovers.isNotEmpty) 'covers': {..._albumCovers},
    'hidden': [for (final track in _hiddenTracks.values) track.encode()],
    if (_olderBin.isNotEmpty)
      'bin': [for (final item in _olderBin) item.toJson()],
    'sorts': {
      for (final MapEntry(:key, :value) in _sorts.entries)
        key: [value.$1, value.$2],
    },
    if (_filters.isNotEmpty) 'filters': _filters,
    'compact': _compactList,
    'stats': _countStatistics,
    'musicVideos': _includeMusicVideos,
    'lyricsOffsets': {..._lyricsOffsets},
    if (_lyricsRates.isNotEmpty) 'lyricsRates': {..._lyricsRates},
    if (_lyricsSources.isNotEmpty)
      'lyricsSources': {
        for (final MapEntry(:key, :value) in _lyricsSources.entries)
          key: value.name,
      },
    if (_addedLyrics.isNotEmpty)
      'addedLyrics': {
        for (final MapEntry(:key, :value) in _addedLyrics.entries)
          key: value.toJson(),
      },
    'overrides': {
      for (final MapEntry(:key, :value) in _overrides.entries)
        key: value.toJson(),
    },
    'lyricsScale': _lyricsScale,
    'lyricsCentered': _lyricsCentered,
    if (!_lyricsSweep) 'lyricsSweep': false,
    if (!_lyricsBlur) 'lyricsBlur': false,
    if (!_lyricsFollow) 'lyricsFollow': false,
    if (!_lyricsTapToSeek) 'lyricsTapToSeek': false,
    if (_lyricsSpacing != 1) 'lyricsSpacing': _lyricsSpacing,
    'effects': _effects.toJson(),
    'replayGain': _replayGain.name,
    'replayGainPreamp': _replayGainPreampDb,
    'crossfade': _crossfadeSeconds,
    if (_volumeBoost != 100) 'volumeBoost': _volumeBoost,
    if (!_gapless) 'gapless': false,
    if (_mixWithOthers) 'mixWithOthers': true,
    if (!_goOnAfterOtherSounds) 'goOnAfterOtherSounds': false,
    'playlists': _playlists.map((playlist) => playlist.toJson()).toList(),
    'played': [
      for (final entry in _history)
        {...entry.file.toJson(), 'at': entry.playedAt.millisecondsSinceEpoch},
    ],
    'positions': {
      for (final MapEntry(:key, :value) in _positions.entries)
        key.toString(): value.inMilliseconds,
    },
    'positionAt': {
      for (final MapEntry(:key, :value) in _positionTimes.entries)
        key.toString(): value,
    },
    'bookmarks': {
      for (final MapEntry(:key, :value) in _bookmarks.entries)
        key.toString(): [
          for (final mark in value)
            {
              'ms': mark.position.inMilliseconds,
              if (mark.label.isNotEmpty) 'label': mark.label,
            },
        ],
    },
  };

  /// Applies [change] and saves. If the save fails the change is reverted, so
  /// what the interface shows always matches what is stored.
  Future<void> _save(void Function() change) async {
    final before = _encodeData();
    change();
    _notify();
    try {
      await _data?.write(_encodeData());
      storageFailed = false;
    } on Exception {
      _decodeData(before);
      storageFailed = true;
      _notify();
      throw const AudioStoreFailure();
    }
  }

  void _scheduleCatalog() {
    final catalog = _catalog;
    if (catalog == null) return;
    _catalogTimer?.cancel();
    final delay = catalogDelay;
    if (delay == null) {
      unawaited(_writeCatalog());
    } else {
      _catalogTimer = Timer(delay, () => unawaited(_writeCatalog()));
    }
  }

  Future<void> _writeCatalog() async {
    try {
      await _catalog?.write({
        'entries': {
          for (final MapEntry(:key, :value) in _entries.entries)
            key.toString(): value.toJson(),
        },
        if (_recap.isNotEmpty)
          'recap': {
            for (final MapEntry(:key, :value) in _recap.entries)
              key: value.toJson(),
          },
      });
    } on Exception {
      storageFailed = true;
      _notify();
    }
  }

  /// Writes any pending catalog changes now.
  Future<void> flush() async {
    if (_catalogTimer?.isActive ?? false) {
      _catalogTimer!.cancel();
      await _writeCatalog();
    }
    await _catalog?.idle;
    await _data?.idle;
  }

  // Settings ---------------------------------------------------------------

  Future<void> setRememberHistory(bool value) => _save(() {
    _rememberHistory = value;
  });

  Future<void> setCountStatistics(bool value) => _save(() {
    _countStatistics = value;
  });

  Future<void> setIncludeMusicVideos(bool value) => _save(() {
    _includeMusicVideos = value;
  });

  Future<void> setLyricsOffset(Uri reference, Duration offset) => _save(() {
    final key = reference.toString();
    if (offset == Duration.zero) {
      _lyricsOffsets.remove(key);
    } else {
      _lyricsOffsets.remove(key);
      _lyricsOffsets[key] = offset.inMilliseconds.clamp(-600000, 600000);
      while (_lyricsOffsets.length > 500) {
        _lyricsOffsets.remove(_lyricsOffsets.keys.first);
      }
    }
  });

  /// Sets the shift and the stretch for [reference] together (a calibration,
  /// or a reset with [LyricsTiming.none]).
  Future<void> setLyricsTiming(Uri reference, LyricsTiming timing) => _save(() {
    final key = reference.toString();
    _lyricsOffsets.remove(key);
    _lyricsRates.remove(key);
    if (timing.offset != Duration.zero) {
      _lyricsOffsets[key] = timing.offset.inMilliseconds.clamp(-600000, 600000);
    }
    if (timing.rate != 1) {
      _lyricsRates[key] = timing.rate.clamp(
        LyricsTiming.minRate,
        LyricsTiming.maxRate,
      );
    }
    while (_lyricsOffsets.length > 500) {
      _lyricsOffsets.remove(_lyricsOffsets.keys.first);
    }
    while (_lyricsRates.length > 500) {
      _lyricsRates.remove(_lyricsRates.keys.first);
    }
  });

  /// Saves externally added offline lyrics for [reference] in PORTA without
  /// touching the original audio file.
  Future<void> setAddedLyrics(
    Uri reference,
    String text, {
    String? sourceName,
  }) async {
    if (text.trim().isEmpty || text.length > maxAddedLyricsChars) {
      throw const AudioStoreLimit(
        'Offline lyrics must be non-empty and under 512 KB.',
      );
    }
    await _save(() {
      final key = reference.toString();
      // Newly added words are the ones to show.
      _lyricsSources.remove(key);
      _addedLyrics.remove(key);
      _addedLyrics[key] = SavedLyrics(
        text: text,
        sourceName: sourceName?.trim().isEmpty ?? true
            ? null
            : sourceName!.trim(),
      );
      var totalChars = _addedLyrics.values.fold<int>(
        0,
        (sum, item) => sum + item.text.length,
      );
      while (_addedLyrics.length > maxAddedLyrics ||
          (totalChars > maxAddedLyricsTotalChars && _addedLyrics.length > 1)) {
        final removed = _addedLyrics.remove(_addedLyrics.keys.first);
        totalChars -= removed?.text.length ?? 0;
      }
    });
  }

  /// Remembers which of the song's lyrics to show; null goes back to the
  /// usual order.
  Future<void> setLyricsSource(Uri reference, LyricsSource? source) =>
      _save(() {
        final key = reference.toString();
        _lyricsSources.remove(key);
        if (source == null) return;
        _lyricsSources[key] = source;
        while (_lyricsSources.length > 500) {
          _lyricsSources.remove(_lyricsSources.keys.first);
        }
      });

  /// Removes externally added offline lyrics for [reference].
  Future<void> clearAddedLyrics(Uri reference) => _save(() {
    _addedLyrics.remove(reference.toString());
  });

  /// Saves edited track details, or removes them when [tags] is empty.
  Future<void> setOverride(Uri reference, AudioTags tags) => _save(() {
    final key = reference.toString();
    if (tags.isEmpty) {
      _overrides.remove(key);
    } else {
      _overrides[key] = tags;
    }
  });

  Future<void> clearOverrides() => _save(_overrides.clear);

  Future<void> setFolderGrid(bool value) => _save(() => _folderGrid = value);

  Future<void> setContinueHome(bool value) =>
      _save(() => _continueHome = value);

  Future<void> setContinueRow(bool value) => _save(() => _continueRow = value);

  Future<void> setRememberQueue(bool value) =>
      _save(() => _rememberQueue = value);

  Future<void> setResumePositions(bool value) => _save(() {
    _resumePositions = value;
    if (!value) {
      _positions.clear();
      _positionTimes.clear();
    }
  });

  Future<void> setTallCover(bool value) => _save(() => _tallCover = value);

  Future<void> setDefaultSpeed(double value) =>
      _save(() => _defaultSpeed = value.clamp(0.25, 4.0));

  Future<void> setSkipIntervals({int? back, int? forward}) => _save(() {
    if (back != null) _skipBackSeconds = back.clamp(1, 600);
    if (forward != null) _skipForwardSeconds = forward.clamp(1, 600);
  });

  Future<void> addMusicFolder(String path) => _save(() {
    if (!_musicFolders.contains(path) && _musicFolders.length < 50) {
      _musicFolders.add(path);
    }
  });

  Future<void> removeMusicFolder(String path) => _save(() {
    _musicFolders.remove(path);
    _excludedMusicFolders.removeWhere(
      (excluded) => _isPathWithin(excluded, path),
    );
  });

  /// Excludes a subfolder of a selected music folder from future scans.
  /// Keeping this bounded prevents a malformed settings file from turning a
  /// refresh into an unbounded path-comparison loop.
  Future<void> excludeMusicFolder(String path) {
    final isSubfolder = _musicFolders.any(
      (root) => _isPathWithin(path, root) && !_samePath(path, root),
    );
    if (!isSubfolder) {
      throw const AudioStoreLimit(
        'Choose a folder inside one of your music folders.',
      );
    }
    return _save(() {
      if (!_excludedMusicFolders.contains(path) &&
          _excludedMusicFolders.length < 200) {
        _excludedMusicFolders.add(path);
      }
    });
  }

  Future<void> includeMusicFolder(String path) =>
      _save(() => _excludedMusicFolders.remove(path));

  /// Hides [file] from the Audio library. Hiding twice keeps one entry.
  Future<void> hideTrack(LibraryFile file) async {
    if (!_hiddenTracks.containsKey(file.reference) &&
        _hiddenTracks.length >= maxHiddenTracks) {
      throw const AudioStoreLimit(
        'You have hidden as many tracks as PORTA can list. Unhide some first.',
      );
    }
    await _save(() {
      _hiddenTracks[file.reference] = HiddenTrack(
        file.reference,
        file.details.name,
      );
    });
  }

  Future<void> unhideTrack(Uri reference) =>
      _save(() => _hiddenTracks.remove(reference));

  Future<void> unhideAll() => _save(_hiddenTracks.clear);

  /// Moves everything PORTA remembers about [from] to [to] after the file was
  /// renamed: where the listener stopped, bookmarks, play counts, edits,
  /// lyrics settings, playlist places and history. [name] is the new file
  /// name.
  Future<void> moveTrack(Uri from, Uri to, String name) async {
    await _save(() => _rekey(from, to, name));
    _moveCatalog(from, to);
  }

  /// Forgets everything PORTA remembers about [reference], after the file was
  /// deleted for good.
  Future<void> forgetTrack(Uri reference) async {
    await _save(() => _rekey(reference, null, null));
    if (_entries.remove(reference) != null) _scheduleCatalog();
  }

  void _moveCatalog(Uri from, Uri to) {
    final entry = _entries.remove(from);
    if (entry == null) return;
    _entries[to] = entry;
    _scheduleCatalog();
  }

  void _rekey(Uri from, Uri? to, String? name) {
    void move<V>(Map<Uri, V> map) {
      final value = map.remove(from);
      if (value != null && to != null) map[to] = value;
    }

    void moveText<V>(Map<String, V> map) {
      final value = map.remove(from.toString());
      if (value != null && to != null) map[to.toString()] = value;
    }

    move(_positions);
    move(_positionTimes);
    move(_bookmarks);
    final wasHidden = _hiddenTracks.remove(from);
    if (wasHidden != null && to != null) {
      _hiddenTracks[to] = HiddenTrack(to, name ?? wasHidden.name);
    }
    moveText(_lyricsOffsets);
    moveText(_lyricsRates);
    moveText(_addedLyrics);
    moveText(_lyricsSources);
    moveText(_overrides);
    for (final playlist in _playlists) {
      for (var i = playlist.entries.length - 1; i >= 0; i--) {
        final entry = playlist.entries[i];
        if (entry.reference != from) continue;
        if (to == null) {
          playlist.entries.removeAt(i);
        } else {
          playlist.entries[i] = LibraryFile(
            to,
            name == null ? entry.details : entry.details.copyWithName(name),
          );
        }
      }
    }
    for (var i = _history.length - 1; i >= 0; i--) {
      final entry = _history[i];
      if (entry.file.reference != from) continue;
      if (to == null) {
        _history.removeAt(i);
      } else {
        _history[i] = HistoryEntry(
          LibraryFile(
            to,
            name == null
                ? entry.file.details
                : entry.file.details.copyWithName(name),
          ),
          entry.playedAt,
        );
      }
    }
  }

  /// Whether [path] is in an excluded folder. Path separators are normalized
  /// so a root such as `/Music` does not accidentally hide `/Music Archive`.
  bool isMusicFolderExcluded(String? path) =>
      path != null &&
      _excludedMusicFolders.any((excluded) => _isPathWithin(path, excluded));

  static bool _isPathWithin(String path, String root) {
    final child = _normalizedPath(path);
    final parent = _normalizedPath(root);
    return child == parent || child.startsWith('$parent/');
  }

  static bool _samePath(String first, String second) =>
      _normalizedPath(first) == _normalizedPath(second);

  static String _normalizedPath(String value) {
    // Backslash is a separator only on Windows; elsewhere it is a legal
    // file-name character and must not be rewritten.
    var result = Platform.isWindows ? value.replaceAll(r'\', '/') : value;
    while (result.length > 1 && result.endsWith('/')) {
      result = result.substring(0, result.length - 1);
    }
    return Platform.isWindows ? result.toLowerCase() : result;
  }

  /// Remembers a list's sort across restarts.
  Future<void> setSort(String list, String sort, bool descending) =>
      _save(() => _sorts[list] = (sort, descending));

  Future<void> setCompactList(bool value) => _save(() => _compactList = value);

  Future<void> setLyricsStyle({
    double? scale,
    bool? centered,
    bool? sweep,
    bool? blur,
    bool? follow,
    bool? tapToSeek,
    double? spacing,
  }) => _save(() {
    if (scale != null) _lyricsScale = scale.clamp(0.8, 2.0);
    if (centered != null) _lyricsCentered = centered;
    if (sweep != null) _lyricsSweep = sweep;
    if (blur != null) _lyricsBlur = blur;
    if (follow != null) _lyricsFollow = follow;
    if (tapToSeek != null) _lyricsTapToSeek = tapToSeek;
    if (spacing != null) _lyricsSpacing = spacing.clamp(0.5, 2.0);
  });

  Future<void> setEffects(AudioEffects effects) =>
      _save(() => _effects = effects);

  Future<void> setReplayGain(ReplayGainMode mode, {double? preampDb}) =>
      _save(() {
        _replayGain = mode;
        if (preampDb != null) {
          _replayGainPreampDb = preampDb.clamp(-15.0, 15.0);
        }
      });

  Future<void> setGapless(bool value) => _save(() => _gapless = value);

  Future<void> setMixWithOthers(bool value) =>
      _save(() => _mixWithOthers = value);

  Future<void> setGoOnAfterOtherSounds(bool value) =>
      _save(() => _goOnAfterOtherSounds = value);

  Future<void> setVolumeBoost(int percent) =>
      _save(() => _volumeBoost = percent.clamp(100, maxVolumeBoost));

  Future<void> setCrossfadeSeconds(int seconds) =>
      _save(() => _crossfadeSeconds = seconds.clamp(0, 12));

  // Playlists --------------------------------------------------------------

  static String _newId() =>
      '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}'
      '${_counter++}';
  static var _counter = 0;

  String _validName(String name, {String? except}) {
    final trimmed = name.trim();
    if (trimmed.isEmpty || trimmed.length > 80) {
      throw const AudioStoreLimit(
        'Enter a playlist name of up to 80 characters.',
      );
    }
    final duplicate = _playlists.any(
      (playlist) =>
          playlist.id != except &&
          playlist.name.toLowerCase() == trimmed.toLowerCase(),
    );
    if (duplicate) {
      throw const AudioStoreLimit('A playlist with this name already exists.');
    }
    return trimmed;
  }

  /// Creates a playlist and returns its id.
  Future<String> createPlaylist(
    String name, {
    List<LibraryFile> files = const [],
  }) async {
    final valid = _validName(name);
    if (_playlists.length >= maxPlaylists) {
      throw const AudioStoreLimit('You have reached the playlist limit.');
    }
    final id = _newId();
    await _save(() {
      _playlists.add(
        Playlist(
          id: id,
          name: valid,
          entries: files.take(maxPlaylistEntries).toList(),
        ),
      );
    });
    return id;
  }

  Future<void> renamePlaylist(String id, String name) async {
    final valid = _validName(name, except: id);
    await _save(() => playlist(id)?.name = valid);
  }

  Future<void> describePlaylist(String id, String description) => _save(() {
    final text = description.trim();
    playlist(id)?.description = text.length > 500
        ? text.substring(0, 500)
        : text;
  });

  /// Deletes the playlist. The audio files it referenced are untouched.
  Future<void> deletePlaylist(String id) =>
      _save(() => _playlists.removeWhere((playlist) => playlist.id == id));

  Future<void> addToPlaylist(String id, List<LibraryFile> files) async {
    final target = playlist(id);
    if (target == null) return;
    if (target.entries.length + files.length > maxPlaylistEntries) {
      throw const AudioStoreLimit('This playlist is full.');
    }
    await _save(() => target.entries.addAll(files));
  }

  Future<void> removeFromPlaylist(String id, int index) => _save(() {
    final entries = playlist(id)?.entries;
    if (entries != null && index >= 0 && index < entries.length) {
      entries.removeAt(index);
    }
  });

  /// Moves the entry at [from] so that it ends at [to].
  Future<void> movePlaylistEntry(String id, int from, int to) => _save(() {
    final entries = playlist(id)?.entries;
    if (entries == null || from < 0 || from >= entries.length) return;
    final entry = entries.removeAt(from);
    entries.insert(to.clamp(0, entries.length), entry);
  });

  // Listening history and statistics ---------------------------------------

  /// Records that [file] was played. Does nothing while history is off.
  Future<void> recordHistory(LibraryFile file) async {
    if (!_rememberHistory) return;
    await _save(() {
      _history.removeWhere((entry) => entry.file.reference == file.reference);
      _history.insert(0, HistoryEntry(file, DateTime.now()));
      if (_history.length > maxHistory) _history.removeLast();
    });
  }

  /// Counts one complete listen. See [AudioController] for the rule.
  void countPlay(Uri reference) {
    if (!_countStatistics) return;
    final entry = _entries.putIfAbsent(
      reference,
      () => CatalogEntry(seen: DateTime.now()),
    );
    entry.plays++;
    entry.lastPlayed = DateTime.now();
    _scheduleCatalog();
    _notify();
  }

  Future<void> removeHistory(Uri reference) => _save(
    () => _history.removeWhere((entry) => entry.file.reference == reference),
  );

  Future<void> clearHistory() => _save(_history.clear);

  void clearStatistics() {
    _recap.clear();
    for (final entry in _entries.values) {
      entry.plays = 0;
      entry.lastPlayed = null;
    }
    _scheduleCatalog();
    _notify();
  }

  // Positions and bookmarks --------------------------------------------------

  /// Saves where a long recording was left. Short or finished tracks clear it.
  Future<void> savePosition(Uri reference, Duration? position) async {
    if (!_resumePositions && position != null) return;
    final current = _positions[reference];
    if (position == current) return;
    await _save(() {
      if (position == null || position <= Duration.zero) {
        _positions.remove(reference);
        _positionTimes.remove(reference);
      } else {
        _positions.remove(reference);
        _positions[reference] = position;
        _positionTimes[reference] = DateTime.now().millisecondsSinceEpoch;
        while (_positions.length > maxPositions) {
          _positionTimes.remove(_positions.keys.first);
          _positions.remove(_positions.keys.first);
        }
      }
    });
  }

  Future<void> clearPositions() => _save(() {
    _positions.clear();
    _positionTimes.clear();
  });

  /// How many bookmarks are saved across every recording.
  int get bookmarkCount =>
      _bookmarks.values.fold(0, (total, marks) => total + marks.length);

  Future<void> clearBookmarks() => _save(_bookmarks.clear);

  Future<void> addBookmark(Uri reference, Bookmark bookmark) => _save(() {
    final marks = _bookmarks.putIfAbsent(reference, () => []);
    if (marks.length >= maxBookmarks) {
      throw const AudioStoreLimit(
        'This file has the maximum number of bookmarks.',
      );
    }
    marks
      ..add(bookmark)
      ..sort((a, b) => a.position.compareTo(b.position));
  });

  Future<void> removeBookmark(Uri reference, int index) => _save(() {
    final marks = _bookmarks[reference];
    if (marks == null || index < 0 || index >= marks.length) return;
    marks.removeAt(index);
    if (marks.isEmpty) _bookmarks.remove(reference);
  });

  // Catalog ----------------------------------------------------------------

  /// Records that [reference] exists. The first discovery time is kept.
  void markSeen(Iterable<Uri> references) {
    var changed = false;
    final now = DateTime.now();
    for (final reference in references) {
      if (_entries.length >= maxCatalog) break;
      if (_entries.containsKey(reference)) continue;
      _entries[reference] = CatalogEntry(seen: now);
      changed = true;
    }
    if (changed) _scheduleCatalog();
  }

  void saveTags(
    Uri reference, {
    required String signature,
    required AudioTags tags,
    Duration? duration,
  }) {
    final entry = _entries.putIfAbsent(
      reference,
      () => CatalogEntry(seen: DateTime.now()),
    );
    entry
      ..signature = signature
      ..tags = tags
      ..duration = duration ?? entry.duration;
    _scheduleCatalog();
  }

  /// Records a duration reported by the playback engine.
  void saveDuration(Uri reference, Duration duration) {
    final entry = _entries[reference];
    if (entry == null || entry.duration == duration) return;
    entry.duration = duration;
    _scheduleCatalog();
  }

  /// Forgets cached tags so they are read again. Discovery dates and play
  /// counts are preserved.
  void clearMetadata() {
    for (final entry in _entries.values) {
      entry
        ..signature = null
        ..tags = null;
    }
    _scheduleCatalog();
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    if (_catalogTimer?.isActive ?? false) {
      _catalogTimer!.cancel();
      unawaited(_writeCatalog());
    }
    super.dispose();
  }
}

class AudioStoreFailure implements Exception {
  const AudioStoreFailure([
    this.message = 'PORTA couldn’t save this change. Try again.',
  ]);

  final String message;
}

/// A track the listener hid from the library, with the name to show for it.
class HiddenTrack {
  const HiddenTrack(this.reference, this.name);

  final Uri reference;
  final String name;

  Map<String, Object?> encode() => {'u': reference.toString(), 'n': name};

  static HiddenTrack? decode(Object? value) {
    if (value is! Map<String, dynamic>) return null;
    final uri = value['u'];
    final name = value['n'];
    if (uri is! String || name is! String) return null;
    final parsed = Uri.tryParse(uri);
    return parsed == null ? null : HiddenTrack(parsed, name);
  }
}

class AudioStoreLimit implements Exception {
  const AudioStoreLimit(this.message);

  final String message;
}
