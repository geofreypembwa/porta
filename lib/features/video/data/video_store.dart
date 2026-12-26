import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../../audio/data/json_file.dart';
import '../../library/local_library.dart';
import '../../../shared/equalizer.dart';
import '../domain/details.dart';
import '../domain/found_details.dart';
import '../domain/smart_list.dart';
import '../domain/watch_stats.dart';
import '../domain/video_item.dart';

enum ResumeMode {
  ask('Ask each time'),
  automatic('Resume automatically'),
  never('Always start from the beginning');

  const ResumeMode(this.label);
  final String label;
}

enum DecoderMode {
  automatic('Automatic'),
  hardware('Prefer hardware'),
  software('Software only');

  const DecoderMode(this.label);
  final String label;
}

/// Subtitle text appearance. Applies to text subtitles drawn by PORTA.
class SubtitleStyle {
  const SubtitleStyle({
    this.size = 32,
    this.color = 0xFFFFFFFF,
    this.background = 0x99000000,
    this.outline = true,
    this.bottom = 24,
    this.font = '',
    this.bold = false,
  });

  /// The faces offered: PORTA's own, and the device's serif and monospace.
  /// An empty name is the usual one.
  static const fonts = {
    '': 'Default',
    'Inter': 'Inter',
    'Plus Jakarta Sans': 'Jakarta',
    'serif': 'Serif',
    'monospace': 'Mono',
  };

  final String font;
  final bool bold;

  static const presets = {
    'Default': SubtitleStyle(),
    'High contrast': SubtitleStyle(color: 0xFFFFEB3B, background: 0xFF000000),
    'Large text': SubtitleStyle(size: 44),
    'Cinema': SubtitleStyle(background: 0x00000000, size: 34),
  };

  final double size;
  final int color;
  final int background;
  final bool outline;

  /// Distance from the bottom of the picture, in logical pixels.
  final double bottom;

  static SubtitleStyle decode(Object? value) {
    if (value is! Map<String, dynamic>) return const SubtitleStyle();
    double number(String key, double fallback, double min, double max) =>
        switch (value[key]) {
          final num n => n.toDouble().clamp(min, max),
          _ => fallback,
        };
    return SubtitleStyle(
      size: number('size', 32, 16, 72),
      color: value['color'] is int ? value['color'] as int : 0xFFFFFFFF,
      background: value['background'] is int
          ? value['background'] as int
          : 0x99000000,
      outline: value['outline'] != false,
      bottom: number('bottom', 24, 0, 600),
      font: fonts.containsKey(value['font']) ? value['font'] as String : '',
      bold: value['bold'] == true,
    );
  }

  Map<String, Object?> toJson() => {
    'size': size,
    'color': color,
    'background': background,
    'outline': outline,
    'bottom': bottom,
    'font': font,
    'bold': bold,
  };

  SubtitleStyle copyWith({
    double? size,
    int? color,
    int? background,
    bool? outline,
    double? bottom,
    String? font,
    bool? bold,
  }) => SubtitleStyle(
    size: size ?? this.size,
    color: color ?? this.color,
    background: background ?? this.background,
    outline: outline ?? this.outline,
    bottom: bottom ?? this.bottom,
    font: font ?? this.font,
    bold: bold ?? this.bold,
  );

  @override
  bool operator ==(Object other) =>
      other is SubtitleStyle &&
      other.size == size &&
      other.color == color &&
      other.background == background &&
      other.outline == outline &&
      other.bottom == bottom &&
      other.font == font &&
      other.bold == bold;

  @override
  int get hashCode =>
      Object.hash(size, color, background, outline, bottom, font, bold);
}

/// Video preferences. Every option here changes real behavior.
/// The playback speed range the player offers.
const minVideoSpeed = 0.25;
const maxVideoSpeed = 8.0;

double _share(Object? value, double fallback, double low, double high) =>
    value is num && value.isFinite
    ? value.toDouble().clamp(low, high)
    : fallback;

class VideoSettings {
  const VideoSettings({
    this.resume = ResumeMode.ask,
    this.autoplay = false,
    this.countdown = true,
    this.seekBack = 10,
    this.seekForward = 10,
    this.defaultSpeed = 1,
    this.controlsTimeout = 3,
    this.skipIntro = false,
    this.pinnedFolders = const [],
    this.hiddenFolders = const [],
    this.soundPreset = 'Flat',
    this.soundGains = const [0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
    this.soundNight = false,
    this.kidsFolders = const [],
    this.kidsVideos = const [],
    this.ownSubtitleStyles = const {},
    this.miniFloating = false,
    this.miniX = 1,
    this.miniY = 1,
    this.miniWidth = 0.55,
    this.doubleTapSeek = true,
    this.doubleTapNext = false,
    this.gestureSensitivity = 1,
    this.swapGestureSides = false,
    this.swipeSeek = true,
    this.brightnessGesture = true,
    this.volumeGesture = true,
    this.pinchZoom = true,
    this.decoder = DecoderMode.automatic,
    this.keepScreenOn = true,
    this.autoPip = false,
    this.subtitleStyle = const SubtitleStyle(),
    this.autoSubtitles = true,
    this.subtitleLanguage = '',
    this.audioLanguage = '',
    this.recordHistory = true,
    this.savePositions = true,
    this.continueRow = true,
    this.continueHome = true,
    this.thumbnails = true,
    this.resumeAudioAfterVideo = false,
    this.backgroundPlay = false,
    this.rememberSpeed = false,
    this.longPressSpeedUp = true,
    this.longPressSpeed = 2,
    this.longPressVibrate = true,
    this.rememberPicture = false,
    this.pictureFit = '',
    this.pictureAspect,
    this.screenshotButton = true,
    this.cameraClips = false,
    this.clipsUp = false,
    this.clipAutoNext = false,
    this.clipMuted = false,
    this.clipSpeed = 1,
  });

  final ResumeMode resume;

  /// Continue to the next video when one ends, outside playlists.
  final bool autoplay;

  /// Waits a few seconds, cancellable, before the next video.
  final bool countdown;
  final int seekBack;
  final int seekForward;
  final double defaultSpeed;

  /// Seconds before playing controls hide. 0 keeps them visible.
  final int controlsTimeout;

  /// The small player floats over PORTA instead of sitting in a bar.
  final bool miniFloating;

  /// Where it floats, as a share of the free room, and how wide it is, as a
  /// share of the screen.
  final double miniX;
  final double miniY;
  final double miniWidth;

  /// Styles saved by name, oldest first.
  final Map<String, SubtitleStyle> ownSubtitleStyles;
  static const maxOwnStyles = 10;

  /// Folders kept at the top of Explore.
  final List<String> pinnedFolders;

  /// Folders left out of Videos. Their files are not touched.
  final List<String> hiddenFolders;
  static const maxFolderMarks = 500;

  /// The video equalizer: the preset's name ('Custom' after a change by
  /// hand), one gain per band, and evening out loud and quiet passages.
  final String soundPreset;
  final List<double> soundGains;
  final bool soundNight;

  AudioEffects get soundEffects => AudioEffects(
    enabled: true,
    preset: soundPreset,
    gains: soundGains,
    night: soundNight,
  );

  /// What Kids view shows: folder paths and video references.
  final List<String> kidsFolders;
  final List<String> kidsVideos;

  static List<String> _paths(Object? value) => [
    if (value is List)
      for (final path in value.take(maxFolderMarks))
        if (path is String && path.isNotEmpty && path.length <= 1024) path,
  ];

  /// Offers to skip a series' intro, where one is marked or named.
  final bool skipIntro;
  final bool doubleTapSeek;

  /// Double-tapping a side changes video instead of skipping seconds.
  final bool doubleTapNext;

  /// How far a swipe reaches; 1 is the usual amount.
  final double gestureSensitivity;

  /// Volume swiped on the right and brightness on the left becomes volume on
  /// the left and brightness on the right.
  final bool swapGestureSides;
  final bool swipeSeek;
  final bool brightnessGesture;
  final bool volumeGesture;
  final bool pinchZoom;
  final DecoderMode decoder;
  final bool keepScreenOn;
  final bool autoPip;
  final SubtitleStyle subtitleStyle;

  /// Load a matching subtitle file found beside the video.
  final bool autoSubtitles;
  final String subtitleLanguage;
  final String audioLanguage;

  /// Recently watched and view counts.
  final bool recordHistory;

  /// Continue watching and resume positions.
  final bool savePositions;

  /// The Continue watching row above the lists.
  final bool continueRow;

  /// The videos among Home's Continue cards.
  final bool continueHome;
  final bool thumbnails;
  final bool resumeAudioAfterVideo;
  final bool backgroundPlay;

  /// Keeps the chosen playback speed for later videos and later visits.
  final bool rememberSpeed;

  /// Holding the picture plays at [longPressSpeed] until the finger lifts.
  final bool longPressSpeedUp;
  final double longPressSpeed;
  final bool longPressVibrate;

  /// Keeps the chosen picture size ([pictureFit], [pictureAspect]).
  final bool rememberPicture;
  final String pictureFit;
  final double? pictureAspect;

  /// Shows the screenshot button at the edge of the player.
  final bool screenshotButton;

  /// Shows what the camera filmed in Clips too. Gallery always has it.
  final bool cameraClips;

  /// Clips are swiped up and down instead of sideways.
  final bool clipsUp;

  /// A clip that ends goes on to the next one instead of repeating.
  final bool clipAutoNext;
  final bool clipMuted;
  final double clipSpeed;

  static VideoSettings decode(Object? value) {
    if (value is! Map<String, dynamic>) return const VideoSettings();
    int seconds(String key, int fallback, int min, int max) =>
        switch (value[key]) {
          final int n => n.clamp(min, max),
          _ => fallback,
        };
    T named<T extends Enum>(List<T> values, String key, T fallback) =>
        values.asNameMap()[value[key]] ?? fallback;
    return VideoSettings(
      resume: named(ResumeMode.values, 'resume', ResumeMode.ask),
      autoplay: value['autoplay'] == true,
      countdown: value['countdown'] != false,
      seekBack: seconds('seekBack', 10, 1, 120),
      seekForward: seconds('seekForward', 10, 1, 120),
      defaultSpeed: switch (value['speed']) {
        final num n => n.toDouble().clamp(minVideoSpeed, maxVideoSpeed),
        _ => 1,
      },
      controlsTimeout: seconds('controlsTimeout', 3, 0, 30),
      skipIntro: value['skipIntro'] == true,
      pinnedFolders: _paths(value['pinnedFolders']),
      hiddenFolders: _paths(value['hiddenFolders']),
      soundPreset:
          value['soundPreset'] == 'Custom' ||
              equalizerPresets.containsKey(value['soundPreset'])
          ? value['soundPreset'] as String
          : 'Flat',
      soundGains: AudioEffects.cleanGains(value['soundGains']),
      soundNight: value['soundNight'] == true,
      kidsFolders: _paths(value['kidsFolders']),
      kidsVideos: _paths(value['kidsVideos']),
      ownSubtitleStyles: {
        if (value['ownSubtitleStyles'] case final Map<String, dynamic> saved)
          for (final MapEntry(:key, :value) in saved.entries.take(maxOwnStyles))
            if (key.isNotEmpty && key.length <= 30)
              key: SubtitleStyle.decode(value),
      },
      miniFloating: value['miniFloating'] == true,
      miniX: _share(value['miniX'], 1, 0, 1),
      miniY: _share(value['miniY'], 1, 0, 1),
      miniWidth: _share(value['miniWidth'], 0.55, 0.3, 0.95),
      doubleTapSeek: value['doubleTapSeek'] != false,
      doubleTapNext: value['doubleTapNext'] == true,
      gestureSensitivity: switch (value['gestureSensitivity']) {
        final num n when n >= 0.25 && n <= 3 => n.toDouble(),
        _ => 1,
      },
      swapGestureSides: value['swapGestureSides'] == true,
      swipeSeek: value['swipeSeek'] != false,
      brightnessGesture: value['brightnessGesture'] != false,
      volumeGesture: value['volumeGesture'] != false,
      pinchZoom: value['pinchZoom'] != false,
      decoder: named(DecoderMode.values, 'decoder', DecoderMode.automatic),
      keepScreenOn: value['keepScreenOn'] != false,
      autoPip: value['autoPip'] == true,
      subtitleStyle: SubtitleStyle.decode(value['subtitleStyle']),
      autoSubtitles: value['autoSubtitles'] != false,
      subtitleLanguage: value['subtitleLanguage'] is String
          ? value['subtitleLanguage'] as String
          : '',
      audioLanguage: value['audioLanguage'] is String
          ? value['audioLanguage'] as String
          : '',
      recordHistory: value['recordHistory'] != false,
      savePositions: value['savePositions'] != false,
      continueRow: value['continueRow'] != false,
      continueHome: value['continueHome'] != false,
      thumbnails: value['thumbnails'] != false,
      resumeAudioAfterVideo: value['resumeAudioAfterVideo'] == true,
      backgroundPlay: value['backgroundPlay'] == true,
      rememberSpeed: value['rememberSpeed'] == true,
      longPressSpeedUp: value['longPressSpeedUp'] != false,
      longPressSpeed: switch (value['longPressSpeed']) {
        final num n => n.toDouble().clamp(0.5, 4.0),
        _ => 2,
      },
      longPressVibrate: value['longPressVibrate'] != false,
      rememberPicture: value['rememberPicture'] == true,
      pictureFit: value['pictureFit'] is String
          ? value['pictureFit'] as String
          : '',
      pictureAspect: switch (value['pictureAspect']) {
        final num n when n >= 0.2 && n <= 5 => n.toDouble(),
        _ => null,
      },
      screenshotButton: value['screenshotButton'] != false,
      cameraClips: value['cameraClips'] == true,
      clipsUp: value['clipsUp'] == true,
      clipAutoNext: value['clipAutoNext'] == true,
      clipMuted: value['clipMuted'] == true,
      clipSpeed: switch (value['clipSpeed']) {
        final num speed when speed >= 0.25 && speed <= 4 => speed.toDouble(),
        _ => 1,
      },
    );
  }

  Map<String, Object?> toJson() => {
    'resume': resume.name,
    'autoplay': autoplay,
    'countdown': countdown,
    'seekBack': seekBack,
    'seekForward': seekForward,
    'speed': defaultSpeed,
    'controlsTimeout': controlsTimeout,
    'skipIntro': skipIntro,
    'pinnedFolders': pinnedFolders,
    'hiddenFolders': hiddenFolders,
    'soundPreset': soundPreset,
    'soundGains': soundGains,
    'soundNight': soundNight,
    'kidsFolders': kidsFolders,
    'kidsVideos': kidsVideos,
    'ownSubtitleStyles': {
      for (final MapEntry(:key, :value) in ownSubtitleStyles.entries)
        key: value.toJson(),
    },
    'miniFloating': miniFloating,
    'miniX': miniX,
    'miniY': miniY,
    'miniWidth': miniWidth,
    'doubleTapSeek': doubleTapSeek,
    'doubleTapNext': doubleTapNext,
    'gestureSensitivity': gestureSensitivity,
    'swapGestureSides': swapGestureSides,
    'swipeSeek': swipeSeek,
    'brightnessGesture': brightnessGesture,
    'volumeGesture': volumeGesture,
    'pinchZoom': pinchZoom,
    'decoder': decoder.name,
    'keepScreenOn': keepScreenOn,
    'autoPip': autoPip,
    'subtitleStyle': subtitleStyle.toJson(),
    'autoSubtitles': autoSubtitles,
    'subtitleLanguage': subtitleLanguage,
    'audioLanguage': audioLanguage,
    'recordHistory': recordHistory,
    'savePositions': savePositions,
    'continueRow': continueRow,
    'continueHome': continueHome,
    'thumbnails': thumbnails,
    'resumeAudioAfterVideo': resumeAudioAfterVideo,
    'backgroundPlay': backgroundPlay,
    'rememberSpeed': rememberSpeed,
    'longPressSpeedUp': longPressSpeedUp,
    'longPressSpeed': longPressSpeed,
    'longPressVibrate': longPressVibrate,
    'rememberPicture': rememberPicture,
    'pictureFit': pictureFit,
    'pictureAspect': pictureAspect,
    'screenshotButton': screenshotButton,
    'cameraClips': cameraClips,
    'clipsUp': clipsUp,
    'clipAutoNext': clipAutoNext,
    'clipMuted': clipMuted,
    'clipSpeed': clipSpeed,
  };

  /// Returns a copy with [changes] applied through the JSON form, which keeps
  /// validation in one place.
  VideoSettings merge(Map<String, Object?> changes) =>
      decode({...toJson(), ...changes});
}

class VideoPlaylist {
  VideoPlaylist({
    required this.id,
    required this.name,
    this.description = '',
    this.pinned = false,
    List<LibraryFile>? entries,
  }) : entries = entries ?? [];

  final String id;
  String name;
  String description;

  /// Shown among the Collections.
  bool pinned;
  final List<LibraryFile> entries;

  static VideoPlaylist? decode(Object? value) {
    if (value is! Map<String, dynamic>) return null;
    final id = value['id'];
    final name = value['name'];
    if (id is! String || name is! String || name.trim().isEmpty) return null;
    final entries = value['entries'];
    return VideoPlaylist(
      id: id,
      name: name,
      description: value['description'] is String
          ? value['description'] as String
          : '',
      pinned: value['pinned'] == true,
      entries: entries is List
          ? entries
                .take(VideoStore.maxPlaylistEntries)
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
    if (pinned) 'pinned': true,
    'entries': entries.map((entry) => entry.toJson()).toList(),
  };
}

class VideoBookmark {
  const VideoBookmark(this.position, {this.name = '', this.note = ''});

  final Duration position;
  final String name;
  final String note;

  Map<String, Object?> toJson() => {
    'ms': position.inMilliseconds,
    if (name.isNotEmpty) 'name': name,
    if (note.isNotEmpty) 'note': note,
  };

  static VideoBookmark? decode(Object? value) {
    if (value is! Map<String, dynamic> || value['ms'] is! int) return null;
    return VideoBookmark(
      Duration(milliseconds: value['ms'] as int),
      name: value['name'] is String ? value['name'] as String : '',
      note: value['note'] is String ? value['note'] as String : '',
    );
  }
}

/// Where a video was left, for Continue watching.
class SavedPosition {
  const SavedPosition(this.position, this.duration, this.savedAt);

  final Duration position;
  final Duration duration;
  final DateTime savedAt;

  double get progress => duration.inMilliseconds <= 0
      ? 0
      : (position.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0);

  Duration get remaining => duration - position;
}

class HistoryEntry {
  const HistoryEntry(this.file, this.watchedAt);

  final LibraryFile file;
  final DateTime watchedAt;
}

/// Facts about one video that PORTA learned. Discovery time is never reset.
class VideoRecord {
  VideoRecord({
    required this.seen,
    this.signature,
    this.info,
    this.views = 0,
    this.lastWatched,
    this.watched = false,
    this.customTitle,
    this.subtitleDelay = Duration.zero,
    this.audioDelay = Duration.zero,
    this.clip,
    this.movie,
    this.series,
    this.music,
  });

  final DateTime seen;
  String? signature;
  VideoInfo? info;
  int views;
  DateTime? lastWatched;

  /// The viewer finished it, or marked it as watched.
  bool watched;
  String? customTitle;
  Duration subtitleDelay;
  Duration audioDelay;

  /// Whether the person put it in Clips or took it out. Null leaves it to its
  /// length and shape.
  bool? clip;

  /// Whether the person put it in Movies or took it out.
  bool? movie;

  /// False when the person took it out of the series its name suggests.
  bool? series;

  /// The person's word on whether this is a music video.
  bool? music;

  static VideoRecord? decode(Object? value) {
    if (value is! Map<String, dynamic> || value['seen'] is! int) return null;
    Duration delay(String key) => value[key] is int
        ? Duration(milliseconds: (value[key] as int).clamp(-600000, 600000))
        : Duration.zero;
    return VideoRecord(
      seen: DateTime.fromMillisecondsSinceEpoch(value['seen'] as int),
      signature: value['sig'] is String ? value['sig'] as String : null,
      info: VideoInfo.decode(value['info']),
      views: value['views'] is int ? value['views'] as int : 0,
      lastWatched: value['last'] is int
          ? DateTime.fromMillisecondsSinceEpoch(value['last'] as int)
          : null,
      watched: value['watched'] == true,
      customTitle: value['title'] is String ? value['title'] as String : null,
      subtitleDelay: delay('subDelay'),
      audioDelay: delay('audioDelay'),
      clip: value['clip'] is bool ? value['clip'] as bool : null,
      movie: value['movie'] is bool ? value['movie'] as bool : null,
      series: value['series'] is bool ? value['series'] as bool : null,
      music: value['music'] is bool ? value['music'] as bool : null,
    );
  }

  Map<String, Object?> toJson() => {
    'seen': seen.millisecondsSinceEpoch,
    if (signature != null) 'sig': signature,
    if (info != null) 'info': info!.toJson(),
    if (views > 0) 'views': views,
    if (lastWatched != null) 'last': lastWatched!.millisecondsSinceEpoch,
    if (watched) 'watched': true,
    if (customTitle != null) 'title': customTitle,
    if (subtitleDelay != Duration.zero)
      'subDelay': subtitleDelay.inMilliseconds,
    if (audioDelay != Duration.zero) 'audioDelay': audioDelay.inMilliseconds,
    'clip': ?clip,
    'movie': ?movie,
    'series': ?series,
    'music': ?music,
  };
}

/// Local Video data. Nothing here ever deletes or changes original files, and
/// it is kept apart from Audio's listening data and PORTA's Recent files.
class VideoStore extends ChangeNotifier {
  VideoStore({this._data, this._catalog, this.catalogDelay, this.posterFolder});

  /// Where pictures chosen as posters are copied; null keeps none.
  final Future<Directory> Function()? posterFolder;
  final _posters = <Uri, String>{};
  static const maxPosterBytes = 8 << 20;

  /// The path of the poster the person chose for [reference], or null.
  String? poster(Uri reference) => _posters[reference];

  /// Keeps a copy of the picture [bytes] as the poster of [reference], or
  /// (null) goes back to the usual one. Returns false for something that is
  /// not a JPEG, PNG or WebP picture within the size limit.
  Future<bool> setPoster(Uri reference, Uint8List? bytes) async {
    final old = _posters[reference];
    String? path;
    if (bytes != null) {
      final folder = await posterFolder?.call();
      if (folder == null || !isPicture(bytes)) return false;
      await folder.create(recursive: true);
      path = '${folder.path}/${_newId()}.img';
      await File(path).writeAsBytes(bytes, flush: true);
    }
    await _save(() {
      if (path == null) {
        _posters.remove(reference);
      } else {
        _posters[reference] = path;
      }
    });
    // Only PORTA's own copy is removed.
    if (old != null && old != path) {
      try {
        await File(old).delete();
      } on FileSystemException {
        // Already gone.
      }
    }
    return true;
  }

  /// Looked-up details, by a film's reference or `show:` and a show's key.
  final _found = <String, FoundDetails>{};

  static String showFoundKey(String showKey) => 'show:$showKey';

  /// What was looked up for [key], unless it is older than it may be kept.
  FoundDetails? found(String key) {
    final found = _found[key];
    return found == null || found.expired(DateTime.now()) ? null : found;
  }

  /// Keeps [details] and a copy of its cover [picture] for [key].
  Future<void> setFound(
    String key,
    FoundDetails details, {
    Uint8List? picture,
  }) async {
    final old = _found[key]?.poster;
    String? path;
    final folder = await posterFolder?.call();
    if (picture != null && folder != null && isPicture(picture)) {
      await folder.create(recursive: true);
      path = '${folder.path}/found-${_newId()}.img';
      await File(path).writeAsBytes(picture, flush: true);
    }
    final saving = _save(() {
      _found[key] = FoundDetails(
        id: details.id,
        title: details.title,
        at: details.at,
        year: details.year,
        overview: details.overview,
        poster: path,
      );
    });
    try {
      await saving;
    } on VideoStoreFailure {
      await _deletePictures([path]);
      rethrow;
    }
    await _deletePictures([old]);
  }

  /// Removes what was looked up for [keys] and PORTA's copies of the covers.
  Future<void> removeFound(Iterable<String> keys) async {
    final gone = <String?>[];
    final list = keys.toList();
    if (list.every((key) => !_found.containsKey(key))) return;
    await _save(() {
      for (final key in list) {
        gone.add(_found.remove(key)?.poster);
      }
    });
    await _deletePictures(gone);
  }

  Future<void> removeAllFound() => removeFound(_found.keys.toList());

  /// Drops what has been kept for as long as it may be.
  Future<void> removeExpiredFound([DateTime? now]) => removeFound([
    for (final MapEntry(:key, :value) in _found.entries)
      if (value.expired(now ?? DateTime.now())) key,
  ]);

  Future<void> _deletePictures(Iterable<String?> paths) async {
    for (final path in paths) {
      if (path == null) continue;
      try {
        await File(path).delete();
      } on FileSystemException {
        // Already gone.
      }
    }
  }

  static bool isPicture(Uint8List bytes) {
    if (bytes.length < 12 || bytes.length > maxPosterBytes) return false;
    bool at(int from, List<int> mark) =>
        [for (var i = 0; i < mark.length; i++) bytes[from + i] == mark[i]]
            .every((same) => same);
    return at(0, const [0xFF, 0xD8, 0xFF]) ||
        at(0, const [0x89, 0x50, 0x4E, 0x47]) ||
        (at(0, 'RIFF'.codeUnits) && at(8, 'WEBP'.codeUnits));
  }

  factory VideoStore.persistent() {
    Future<File> Function() locate(String name) => () async {
      final support = await getApplicationSupportDirectory();
      return File.fromUri(support.uri.resolve(name));
    };
    return VideoStore(
      data: JsonFile(locate('porta-video-v1.json'), maxBytes: 4 << 20),
      catalog: JsonFile(
        locate('porta-video-catalog-v1.json'),
        maxBytes: 24 << 20,
      ),
      catalogDelay: const Duration(seconds: 3),
      posterFolder: () async {
        final support = await getApplicationSupportDirectory();
        return Directory.fromUri(support.uri.resolve('video-posters/'));
      },
    );
  }

  static const maxPlaylists = 200;
  static const maxPlaylistEntries = 2000;
  static const maxHistory = 300;
  static const maxPositions = 1000;
  static const maxBookmarks = 200;
  static const maxCatalog = 50000;
  static const maxDetails = 2000;

  final _details = <Uri, VideoDetails>{};
  final _showDetails = <String, VideoDetails>{};

  /// Where each season's intro begins and ends, by "show|season".
  final _intros = <String, (Duration, Duration?)>{};

  final JsonFile? _data;
  final JsonFile? _catalog;
  final Duration? catalogDelay;
  Timer? _catalogTimer;
  bool _disposed = false;

  VideoSettings _settings = const VideoSettings();
  final _playlists = <VideoPlaylist>[];
  final _smartLists = <SmartList>[];
  static const maxSmartLists = 30;
  static const watchLaterId = 'watch-later';
  final _history = <HistoryEntry>[];
  final _positions = <Uri, SavedPosition>{};
  final _bookmarks = <Uri, List<VideoBookmark>>{};
  final _records = <Uri, VideoRecord>{};
  final _folders = <String>[];
  final _sorts = <String, (String, bool)>{};
  final _grid = <String, bool>{};
  final _filters = <String, Map<String, Object?>>{};

  bool storageFailed = false;

  VideoSettings get settings => _settings;
  List<VideoPlaylist> get playlists => List.unmodifiable(_playlists);
  VideoPlaylist? playlist(String id) =>
      _playlists.where((playlist) => playlist.id == id).firstOrNull;

  /// Whether a video is in PORTA's bin. Its place and history are kept for
  /// Restore, but no list shows it meanwhile.
  bool Function(Uri reference) isAway = (_) => false;

  List<HistoryEntry> get history => List.unmodifiable([
    for (final entry in _history)
      if (!isAway(entry.file.reference)) entry,
  ]);

  /// Time watched per title, without the videos in the bin or Haven.
  List<(String, Duration)> watchTotals(int span, DateTime now) {
    String bare(String name) {
      final dot = name.lastIndexOf('.');
      return dot > 0 ? name.substring(0, dot) : name;
    }

    final away = <String>{
      for (final entry in _history)
        if (isAway(entry.file.reference)) bare(entry.file.details.name),
      for (final reference in {..._records.keys, ..._positions.keys})
        if (isAway(reference)) ...[
          ?_records[reference]?.customTitle,
          if (reference.isScheme('file')) bare(reference.pathSegments.last),
        ],
    };
    return [
      for (final total in watched.totals(span, now))
        if (!away.contains(total.$1)) total,
    ];
  }

  /// A playlist's entries without the videos in the bin or Haven, which it
  /// keeps for when they return.
  List<LibraryFile> shownEntries(VideoPlaylist playlist) => [
    for (final entry in playlist.entries)
      if (!isAway(entry.reference)) entry,
  ];

  SavedPosition? position(Uri reference) => _positions[reference];
  Map<Uri, SavedPosition> get positions => Map.unmodifiable({
    for (final MapEntry(:key, :value) in _positions.entries)
      if (!isAway(key)) key: value,
  });
  List<VideoBookmark> bookmarks(Uri reference) =>
      List.unmodifiable(_bookmarks[reference] ?? const []);
  VideoRecord? record(Uri reference) => _records[reference];
  List<String> get videoFolders => List.unmodifiable(_folders);

  /// The saved sort for a list, as (sort name, descending).
  (String, bool)? sortFor(String list) => _sorts[list];
  bool? gridFor(String list) => _grid[list];
  Map<String, Object?>? filterFor(String list) => _filters[list];

  Future<void> setFilter(String list, Map<String, Object?> filter) => _save(() {
    if (filter.isEmpty) {
      _filters.remove(list);
    } else {
      _filters[list] = filter;
    }
  });

  WatchState watchState(Uri reference) {
    if (_records[reference]?.watched ?? false) return WatchState.watched;
    return _positions.containsKey(reference)
        ? WatchState.inProgress
        : WatchState.unwatched;
  }

  Future<void> load() async {
    try {
      _decodeData(await _data?.read() ?? const {});
      final catalog = await _catalog?.read() ?? const {};
      watched.read(catalog['watched']);
      if (catalog['entries'] case final Map<String, dynamic> entries) {
        for (final MapEntry(:key, :value) in entries.entries.take(maxCatalog)) {
          final reference = Uri.tryParse(key);
          final record = VideoRecord.decode(value);
          if (reference != null && record != null) _records[reference] = record;
        }
      }
      storageFailed = false;
      await removeExpiredFound();
    } on Exception {
      storageFailed = true;
      // The next save writes over what could not be read, so keep a copy.
      await _data?.keepAside();
      await _catalog?.keepAside();
    }
    _notify();
  }

  void _decodeData(Map<String, dynamic> data) {
    _settings = VideoSettings.decode(data['settings']);
    _smartLists
      ..clear()
      ..addAll(
        (data['smartLists'] is List ? data['smartLists'] as List : const [])
            .take(maxSmartLists)
            .map(SmartList.decode)
            .whereType<SmartList>(),
      );
    _playlists
      ..clear()
      ..addAll(
        (data['playlists'] is List ? data['playlists'] as List : const [])
            .take(maxPlaylists)
            .map(VideoPlaylist.decode)
            .whereType<VideoPlaylist>(),
      );
    _history.clear();
    if (data['history'] case final List history) {
      for (final item in history.take(maxHistory)) {
        if (item is! Map<String, dynamic>) continue;
        final file = LibraryFile.decode(item);
        if (file != null && item['at'] is int) {
          _history.add(
            HistoryEntry(
              file,
              DateTime.fromMillisecondsSinceEpoch(item['at'] as int),
            ),
          );
        }
      }
    }
    _positions.clear();
    if (data['positions'] case final Map<String, dynamic> positions) {
      for (final MapEntry(:key, :value) in positions.entries.take(
        maxPositions,
      )) {
        final reference = Uri.tryParse(key);
        if (reference == null || value is! Map<String, dynamic>) continue;
        final ms = value['ms'];
        final total = value['duration'];
        final at = value['at'];
        if (ms is int && total is int && at is int && ms > 0 && total > 0) {
          _positions[reference] = SavedPosition(
            Duration(milliseconds: ms),
            Duration(milliseconds: total),
            DateTime.fromMillisecondsSinceEpoch(at),
          );
        }
      }
    }
    _bookmarks.clear();
    if (data['bookmarks'] case final Map<String, dynamic> bookmarks) {
      for (final MapEntry(:key, :value) in bookmarks.entries.take(
        maxPositions,
      )) {
        final reference = Uri.tryParse(key);
        if (reference == null || value is! List) continue;
        final marks = value
            .take(maxBookmarks)
            .map(VideoBookmark.decode)
            .whereType<VideoBookmark>()
            .toList();
        if (marks.isNotEmpty) _bookmarks[reference] = marks;
      }
    }
    _details.clear();
    if (data['details'] case final Map<String, dynamic> details) {
      for (final MapEntry(:key, :value) in details.entries.take(maxDetails)) {
        final reference = Uri.tryParse(key);
        final decoded = VideoDetails.decode(value);
        if (reference != null && decoded != null) _details[reference] = decoded;
      }
    }
    _showDetails.clear();
    if (data['shows'] case final Map<String, dynamic> shows) {
      for (final MapEntry(:key, :value) in shows.entries.take(maxDetails)) {
        if (VideoDetails.decode(value) case final decoded?) {
          _showDetails[key] = decoded;
        }
      }
    }
    _intros.clear();
    if (data['intros'] case final Map<String, dynamic> intros) {
      for (final MapEntry(:key, :value) in intros.entries.take(maxDetails)) {
        if (value case [final int start, final Object? end] when start >= 0) {
          _intros[key] = (
            Duration(milliseconds: start),
            end is int && end > start ? Duration(milliseconds: end) : null,
          );
        }
      }
    }
    _folders
      ..clear()
      ..addAll(
        (data['folders'] is List ? data['folders'] as List : const [])
            .whereType<String>()
            .take(50),
      );
    _filters.clear();
    if (data['filters'] case final Map<String, dynamic> filters) {
      for (final MapEntry(:key, :value) in filters.entries.take(100)) {
        if (value is Map<String, dynamic>) _filters[key] = value;
      }
    }
    _posters.clear();
    if (data['posters'] case final Map<String, dynamic> posters) {
      for (final MapEntry(:key, :value) in posters.entries.take(5000)) {
        final uri = Uri.tryParse(key);
        if (uri != null && value is String) _posters[uri] = value;
      }
    }
    _found.clear();
    if (data['found'] case final Map<String, dynamic> found) {
      for (final MapEntry(:key, :value) in found.entries.take(5000)) {
        if (FoundDetails.decode(value) case final decoded?) {
          _found[key] = decoded;
        }
      }
    }
    _sorts.clear();
    if (data['sorts'] case final Map<String, dynamic> sorts) {
      for (final MapEntry(:key, :value) in sorts.entries.take(100)) {
        if (value is List && value.length == 2 && value[0] is String) {
          _sorts[key] = (value[0] as String, value[1] == true);
        }
      }
    }
    _grid.clear();
    if (data['grid'] case final Map<String, dynamic> grid) {
      for (final MapEntry(:key, :value) in grid.entries.take(100)) {
        if (value is bool) _grid[key] = value;
      }
    }
  }

  Map<String, Object?> _encodeData() => {
    'settings': _settings.toJson(),
    'playlists': _playlists.map((playlist) => playlist.toJson()).toList(),
    'smartLists': [for (final list in _smartLists) list.toJson()],
    'history': [
      for (final entry in _history)
        {...entry.file.toJson(), 'at': entry.watchedAt.millisecondsSinceEpoch},
    ],
    'positions': {
      for (final MapEntry(:key, :value) in _positions.entries)
        key.toString(): {
          'ms': value.position.inMilliseconds,
          'duration': value.duration.inMilliseconds,
          'at': value.savedAt.millisecondsSinceEpoch,
        },
    },
    'bookmarks': {
      for (final MapEntry(:key, :value) in _bookmarks.entries)
        key.toString(): [for (final mark in value) mark.toJson()],
    },
    'details': {
      for (final MapEntry(:key, :value) in _details.entries)
        key.toString(): value.toJson(),
    },
    'shows': {
      for (final MapEntry(:key, :value) in _showDetails.entries)
        key: value.toJson(),
    },
    'intros': {
      for (final MapEntry(:key, :value) in _intros.entries)
        key: [value.$1.inMilliseconds, value.$2?.inMilliseconds],
    },
    // Copies: a failed save puts these back.
    'folders': [..._folders],
    'sorts': {
      for (final MapEntry(:key, :value) in _sorts.entries)
        key: [value.$1, value.$2],
    },
    'grid': {..._grid},
    'posters': {
      for (final MapEntry(:key, :value) in _posters.entries) '$key': value,
    },
    'filters': {..._filters},
    'found': {
      for (final MapEntry(:key, :value) in _found.entries) key: value.toJson(),
    },
  };

  /// Applies [change] and saves. A failed save restores the previous state,
  /// so the interface never shows data that was not stored.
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
      throw const VideoStoreFailure();
    }
  }

  void _scheduleCatalog() {
    if (_catalog == null) return;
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
        'watched': watched.toJson(),
        'entries': {
          for (final MapEntry(:key, :value) in _records.entries)
            key.toString(): value.toJson(),
        },
      });
    } on Exception {
      storageFailed = true;
      _notify();
    }
  }

  Future<void> flush() async {
    if (_catalogTimer?.isActive ?? false) {
      _catalogTimer!.cancel();
      await _writeCatalog();
    }
    await _catalog?.idle;
    await _data?.idle;
  }

  /// Moves everything kept about a video from [from] to [to], where its file
  /// now is.
  Future<void> replaceReference(Uri from, Uri to) async {
    if (_records.remove(from) case final record?) {
      _records[to] = record;
      _scheduleCatalog();
    }
    await _rekey(from, to);
  }

  /// Forgets everything kept about a video that was removed for good.
  Future<void> forgetReference(Uri reference) async {
    if (_records.remove(reference) != null) _scheduleCatalog();
    await _rekey(reference, null);
  }

  Future<void> _rekey(Uri from, Uri? to) async {
    // Pictures PORTA made for a video removed for good go with it.
    final gone = to == null ? [_posters[from], _found['$from']?.poster] : null;
    await _save(() => _move(from, to));
    if (gone != null) await _deletePictures(gone);
  }

  void _move(Uri from, Uri? to) {
    void move<V>(Map<Uri, V> map) {
      final value = map.remove(from);
      if (value != null && to != null) map[to] = value;
    }

    move(_details);
    move(_posters);
    if (_found.remove('$from') case final found? when to != null) {
      _found['$to'] = found;
    }

    LibraryFile renamed(LibraryFile file) =>
        LibraryFile(to!, file.details.copyWithName(to.pathSegments.last));

    move(_positions);
    move(_bookmarks);
    for (final entries in _playlists.map((playlist) => playlist.entries)) {
      for (var i = entries.length - 1; i >= 0; i--) {
        if (entries[i].reference != from) continue;
        if (to == null) {
          entries.removeAt(i);
        } else {
          entries[i] = renamed(entries[i]);
        }
      }
    }
    for (var i = _history.length - 1; i >= 0; i--) {
      final entry = _history[i];
      if (entry.file.reference != from) continue;
      if (to == null) {
        _history.removeAt(i);
      } else {
        _history[i] = HistoryEntry(renamed(entry.file), entry.watchedAt);
      }
    }
  }

  // Settings and list preferences ----------------------------------------------

  Future<void> updateSettings(Map<String, Object?> changes) =>
      _save(() => _settings = _settings.merge(changes));

  Future<void> setSubtitleStyle(SubtitleStyle style) =>
      updateSettings({'subtitleStyle': style.toJson()});

  Future<void> setFolderPinned(String path, bool pinned) =>
      _mark('pinnedFolders', _settings.pinnedFolders, path, pinned);

  Future<void> setFolderHidden(String path, bool hidden) =>
      _mark('hiddenFolders', _settings.hiddenFolders, path, hidden);

  Future<void> setKidsFolder(String path, bool shown) =>
      _mark('kidsFolders', _settings.kidsFolders, path, shown);

  Future<void> setKidsVideo(String reference, bool shown) =>
      _mark('kidsVideos', _settings.kidsVideos, reference, shown);

  /// Puts [value] in one of the marked lists or takes it out. A full list
  /// refuses it rather than dropping it on the next start.
  Future<void> _mark(
    String key,
    List<String> now,
    String value,
    bool on,
  ) async {
    final others = [
      for (final other in now)
        if (other != value) other,
    ];
    if (on && others.length >= VideoSettings.maxFolderMarks) {
      throw const VideoStoreLimit(
        'That list is full. Take something out first.',
      );
    }
    await updateSettings({
      key: [...others, if (on) value],
    });
  }

  /// Time watched by day, for the recap.
  final watched = WatchStats();

  /// Adds playing time to today's total, unless watch history is off.
  void addWatched(String title, Duration time) {
    if (!_settings.recordHistory) return;
    watched.add(title, time, DateTime.now());
    // Playing reports many times a second; one write a while is enough.
    if (!(_catalogTimer?.isActive ?? false)) _scheduleCatalog();
  }

  /// Keeps [style] under [name], or (null) forgets that name. Past the limit,
  /// the oldest saved style makes room.
  Future<void> saveSubtitleStyle(String name, SubtitleStyle? style) {
    final saved = {..._settings.ownSubtitleStyles}..remove(name);
    if (style != null) saved[name] = style;
    while (saved.length > VideoSettings.maxOwnStyles) {
      saved.remove(saved.keys.first);
    }
    return updateSettings({
      'ownSubtitleStyles': {
        for (final MapEntry(:key, :value) in saved.entries) key: value.toJson(),
      },
    });
  }

  Future<void> setSort(String list, String sort, bool descending) =>
      _save(() => _sorts[list] = (sort, descending));

  Future<void> setGrid(String list, bool grid) =>
      _save(() => _grid[list] = grid);

  Future<void> addVideoFolder(String path) => _save(() {
    if (!_folders.contains(path) && _folders.length < 50) _folders.add(path);
  });

  Future<void> removeVideoFolder(String path) =>
      _save(() => _folders.remove(path));

  // Playlists ------------------------------------------------------------------

  static var _counter = 0;
  static String _newId() =>
      '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}${_counter++}';

  String _validName(String name, {String? except}) {
    final trimmed = name.trim();
    if (trimmed.isEmpty || trimmed.length > 80) {
      throw const VideoStoreLimit(
        'Enter a playlist name of up to 80 characters.',
      );
    }
    if (_playlists.any(
      (playlist) =>
          playlist.id != except &&
          playlist.name.toLowerCase() == trimmed.toLowerCase(),
    )) {
      throw const VideoStoreLimit('A playlist with this name already exists.');
    }
    return trimmed;
  }

  Future<String> createPlaylist(
    String name, {
    List<LibraryFile> files = const [],
  }) async {
    final valid = _validName(name);
    if (_playlists.length >= maxPlaylists) {
      throw const VideoStoreLimit('You have reached the playlist limit.');
    }
    final id = _newId();
    await _save(
      () => _playlists.add(
        VideoPlaylist(
          id: id,
          name: valid,
          entries: files.take(maxPlaylistEntries).toList(),
        ),
      ),
    );
    return id;
  }

  bool isWatchLater(Uri reference) =>
      playlist(watchLaterId)?.entries
          .any((entry) => entry.reference == reference) ??
      false;

  /// Puts a video on the Watch later list, making the list on first use, or
  /// takes it off.
  Future<void> setWatchLater(LibraryFile file, bool later) => _save(() {
    var list = playlist(watchLaterId);
    if (list == null) {
      if (!later || _playlists.length >= maxPlaylists) return;
      list = VideoPlaylist(id: watchLaterId, name: 'Watch later');
      _playlists.add(list);
    }
    list.entries.removeWhere((entry) => entry.reference == file.reference);
    if (later && list.entries.length < maxPlaylistEntries) {
      list.entries.add(file);
    }
  });

  /// Shows a playlist among the Collections, or takes it from there.
  Future<void> pinPlaylist(String id, bool pinned) =>
      _save(() => playlist(id)?.pinned = pinned);

  List<SmartList> get smartLists => List.unmodifiable(_smartLists);

  /// Adds a smart list (empty id) or replaces the one with the same id.
  Future<void> saveSmartList(SmartList list) => _save(() {
    final at = _smartLists.indexWhere((old) => old.id == list.id);
    if (at >= 0) {
      _smartLists[at] = list;
    } else if (_smartLists.length < maxSmartLists) {
      _smartLists.add(
        SmartList.decode({...list.toJson(), 'id': _newId()}) ?? list,
      );
    }
  });

  Future<void> deleteSmartList(String id) =>
      _save(() => _smartLists.removeWhere((list) => list.id == id));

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

  /// Deletes the playlist only. The videos it referenced are untouched.
  Future<void> deletePlaylist(String id) =>
      _save(() => _playlists.removeWhere((playlist) => playlist.id == id));

  /// Adds [files] to the end. A video may appear in a playlist more than once
  /// when the viewer adds it again on purpose.
  Future<void> addToPlaylist(String id, List<LibraryFile> files) async {
    final target = playlist(id);
    if (target == null) return;
    if (target.entries.length + files.length > maxPlaylistEntries) {
      throw const VideoStoreLimit('This playlist is full.');
    }
    await _save(() => target.entries.addAll(files));
  }

  Future<void> removeFromPlaylist(String id, int index) => _save(() {
    final entries = playlist(id)?.entries;
    if (entries != null && index >= 0 && index < entries.length) {
      entries.removeAt(index);
    }
  });

  Future<void> movePlaylistEntry(String id, int from, int to) => _save(() {
    final entries = playlist(id)?.entries;
    if (entries == null || from < 0 || from >= entries.length) return;
    final entry = entries.removeAt(from);
    entries.insert(to.clamp(0, entries.length), entry);
  });

  // Watching -------------------------------------------------------------------

  VideoRecord _recordFor(Uri reference) =>
      _records.putIfAbsent(reference, () => VideoRecord(seen: DateTime.now()));

  /// Adds the video to Recently watched. Does nothing while history is off.
  Future<void> recordWatch(LibraryFile file) async {
    if (!_settings.recordHistory) return;
    await _save(() {
      _history.removeWhere((entry) => entry.file.reference == file.reference);
      _history.insert(0, HistoryEntry(file, DateTime.now()));
      if (_history.length > maxHistory) _history.removeLast();
    });
    _recordFor(file.reference).lastWatched = DateTime.now();
    _scheduleCatalog();
  }

  /// Counts one view. See VideoPlayback for the counting rule.
  void countView(Uri reference) {
    if (!_settings.recordHistory) return;
    _recordFor(reference).views++;
    _scheduleCatalog();
    _notify();
  }

  /// Saves where a video was left. Positions in the first 10 seconds or the
  /// last 10 seconds are not worth resuming and clear the saved position.
  Future<void> savePosition(
    Uri reference,
    Duration position,
    Duration duration,
  ) async {
    if (!_settings.savePositions) return;
    final meaningful =
        duration > const Duration(seconds: 30) &&
        position >= const Duration(seconds: 10) &&
        position <= duration - const Duration(seconds: 10);
    if (!meaningful) {
      if (_positions.containsKey(reference)) await clearPosition(reference);
      return;
    }
    await _save(() {
      _positions.remove(reference);
      _positions[reference] = SavedPosition(position, duration, DateTime.now());
      while (_positions.length > maxPositions) {
        _positions.remove(_positions.keys.first);
      }
    });
  }

  Future<void> clearPosition(Uri reference) =>
      _save(() => _positions.remove(reference));

  /// Marks a video watched or unwatched. Never changes the view count.
  Future<void> setWatched(Iterable<Uri> references, bool watched) async {
    for (final reference in references) {
      _recordFor(reference).watched = watched;
    }
    _scheduleCatalog();
    if (watched) {
      await _save(() => references.forEach(_positions.remove));
    } else {
      _notify();
    }
  }

  Future<void> removeHistory(Uri reference) => _save(
    () => _history.removeWhere((entry) => entry.file.reference == reference),
  );

  Future<void> clearHistory() {
    watched.days.clear();
    _scheduleCatalog();
    return _save(_history.clear);
  }

  void clearViewCounts() {
    for (final record in _records.values) {
      record
        ..views = 0
        ..lastWatched = null;
    }
    _scheduleCatalog();
    _notify();
  }

  Future<void> clearPositions() => _save(_positions.clear);

  /// How many bookmarks are saved across every video.
  int get bookmarkCount =>
      _bookmarks.values.fold(0, (total, marks) => total + marks.length);

  Future<void> clearBookmarks() => _save(_bookmarks.clear);

  // Bookmarks ------------------------------------------------------------------

  Future<void> addBookmark(Uri reference, VideoBookmark bookmark) => _save(() {
    final marks = _bookmarks.putIfAbsent(reference, () => []);
    if (marks.length >= maxBookmarks) {
      throw const VideoStoreLimit(
        'This video has the maximum number of bookmarks.',
      );
    }
    marks
      ..add(bookmark)
      ..sort((a, b) => a.position.compareTo(b.position));
  });

  Future<void> updateBookmark(
    Uri reference,
    int index,
    VideoBookmark bookmark,
  ) => _save(() {
    final marks = _bookmarks[reference];
    if (marks == null || index < 0 || index >= marks.length) return;
    marks[index] = bookmark;
  });

  Future<void> removeBookmark(Uri reference, int index) => _save(() {
    final marks = _bookmarks[reference];
    if (marks == null || index < 0 || index >= marks.length) return;
    marks.removeAt(index);
    if (marks.isEmpty) _bookmarks.remove(reference);
  });

  // Per-video preferences and catalog -------------------------------------------

  void setDelays(Uri reference, {Duration? subtitle, Duration? audio}) {
    final record = _recordFor(reference);
    if (subtitle != null) record.subtitleDelay = subtitle;
    if (audio != null) record.audioDelay = audio;
    _scheduleCatalog();
  }

  void setCustomTitle(Uri reference, String? title) {
    final trimmed = title?.trim();
    _recordFor(reference).customTitle = trimmed == null || trimmed.isEmpty
        ? null
        : trimmed;
    _scheduleCatalog();
    _notify();
  }

  /// Puts a video in Clips or takes it out, whatever its length and shape.
  void setClip(Uri reference, bool clip) {
    _recordFor(reference).clip = clip;
    _scheduleCatalog();
    _notify();
  }

  /// Puts a video in Movies or takes it out, whatever its name and length.
  void setMovie(Uri reference, bool movie) {
    _recordFor(reference).movie = movie;
    _scheduleCatalog();
    _notify();
  }

  /// Lists a video among the music videos, or takes it off that list.
  void setMusic(Uri reference, bool music) {
    _recordFor(reference).music = music;
    _scheduleCatalog();
    _notify();
  }

  /// Takes a video out of its series, or (null) lets its name decide again.
  void setSeries(Uri reference, bool? series) {
    _recordFor(reference).series = series;
    _scheduleCatalog();
    _notify();
  }

  VideoDetails details(Uri reference) =>
      _details[reference] ?? VideoDetails.empty;

  /// Empty details are forgotten.
  Future<void> setDetails(Uri reference, VideoDetails details) => _save(() {
    if (details.isEmpty) {
      _details.remove(reference);
    } else if (_details.length < maxDetails ||
        _details.containsKey(reference)) {
      _details[reference] = details;
    }
  });

  /// Details of a series, by its name in lower case.
  VideoDetails showDetails(String key) =>
      _showDetails[key] ?? VideoDetails.empty;

  Future<void> setShowDetails(String key, VideoDetails details) => _save(() {
    if (details.isEmpty) {
      _showDetails.remove(key);
    } else if (_showDetails.length < maxDetails ||
        _showDetails.containsKey(key)) {
      _showDetails[key] = details;
    }
  });

  /// The intro marked for a season: its start and, once given, its end.
  (Duration, Duration?)? intro(String season) => _intros[season];

  /// Marks one end of a season's intro. The other end is kept while the two
  /// still make sense together.
  Future<void> markIntro(String season, {Duration? start, Duration? end}) =>
      _save(() {
        if (!_intros.containsKey(season) && _intros.length >= maxDetails) {
          return;
        }
        final old = _intros[season];
        final from = start ?? old?.$1 ?? Duration.zero;
        var to = end ?? old?.$2;
        if (to != null && to <= from) to = null;
        _intros[season] = (from, to);
      });

  void markSeen(Iterable<Uri> references) {
    var changed = false;
    final now = DateTime.now();
    for (final reference in references) {
      if (_records.length >= maxCatalog) break;
      if (_records.containsKey(reference)) continue;
      _records[reference] = VideoRecord(seen: now);
      changed = true;
    }
    if (changed) _scheduleCatalog();
  }

  void saveInfo(
    Uri reference, {
    required String signature,
    required VideoInfo info,
  }) {
    _recordFor(reference)
      ..signature = signature
      ..info = info;
    _scheduleCatalog();
  }

  /// Records a duration reported by the engine while playing.
  void saveDuration(Uri reference, Duration duration) {
    final record = _recordFor(reference);
    if (record.info?.duration == duration) return;
    record.info = (record.info ?? VideoInfo.empty).withDuration(duration);
    _scheduleCatalog();
  }

  /// Forgets technical metadata so it is read again. Keeps discovery dates,
  /// views, watched state, titles and delays.
  void clearMetadata() {
    for (final record in _records.values) {
      record
        ..signature = null
        ..info = null;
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

class VideoStoreFailure implements Exception {
  const VideoStoreFailure();

  String get message => 'PORTA couldn’t save this change. Try again.';
}

class VideoStoreLimit implements Exception {
  const VideoStoreLimit(this.message);

  final String message;
}
