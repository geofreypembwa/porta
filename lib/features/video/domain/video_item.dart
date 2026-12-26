import 'dart:io';

import '../../files/file_details.dart';
import '../../library/local_library.dart';

/// Technical facts read from a video container. Every field is optional:
/// PORTA shows only values a source reported and never infers them from a
/// filename (a name containing "4K" proves nothing).
class VideoInfo {
  const VideoInfo({
    this.duration,
    this.width,
    this.height,
    this.rotation,
    this.bitrate,
    this.hasAudio,
    this.mime,
    this.title,
    this.frameCount,
    this.colorTransfer,
  });

  static const empty = VideoInfo();

  final Duration? duration;

  /// Coded dimensions, before rotation.
  final int? width;
  final int? height;

  /// Clockwise rotation in degrees stored in the container.
  final int? rotation;
  final int? bitrate;
  final bool? hasAudio;
  final String? mime;
  final String? title;
  final int? frameCount;

  /// Android `MediaFormat.COLOR_TRANSFER_*`: 6 is PQ (HDR10), 7 is HLG.
  final int? colorTransfer;

  bool get rotated => rotation == 90 || rotation == 270;

  /// Display width and height after rotation.
  int? get displayWidth => rotated ? height : width;
  int? get displayHeight => rotated ? width : height;

  /// True only when the container reports an HDR transfer function. This is
  /// source metadata; it does not mean the screen renders HDR.
  bool get hdrMetadata => colorTransfer == 6 || colorTransfer == 7;

  /// Average frame rate from the reported frame count, when both are known.
  double? get averageFrameRate {
    final count = frameCount;
    final length = duration;
    if (count == null || length == null || length.inMilliseconds <= 0) {
      return null;
    }
    return count * 1000 / length.inMilliseconds;
  }

  static VideoInfo fromMap(Map<Object?, Object?> map) {
    int? number(String key) => switch (map[key]) {
      final int value when value > 0 => value,
      _ => null,
    };
    return VideoInfo(
      duration: switch (number('durationMs')) {
        final int ms => Duration(milliseconds: ms),
        null => null,
      },
      width: number('width'),
      height: number('height'),
      rotation: switch (map['rotation']) {
        final int value when const {0, 90, 180, 270}.contains(value) => value,
        _ => null,
      },
      bitrate: number('bitrate'),
      hasAudio: map['hasAudio'] is bool ? map['hasAudio'] as bool : null,
      mime: map['mime'] is String ? map['mime'] as String : null,
      title: switch (map['title']) {
        final String value when value.trim().isNotEmpty => value.trim(),
        _ => null,
      },
      frameCount: number('frameCount'),
      colorTransfer: number('colorTransfer'),
    );
  }

  static VideoInfo? decode(Object? value) =>
      value is Map<String, dynamic> ? fromMap(value) : null;

  Map<String, Object?> toJson() => {
    if (duration != null) 'durationMs': duration!.inMilliseconds,
    if (width != null) 'width': width,
    if (height != null) 'height': height,
    if (rotation != null) 'rotation': rotation,
    if (bitrate != null) 'bitrate': bitrate,
    if (hasAudio != null) 'hasAudio': hasAudio,
    if (mime != null) 'mime': mime,
    if (title != null) 'title': title,
    if (frameCount != null) 'frameCount': frameCount,
    if (colorTransfer != null) 'colorTransfer': colorTransfer,
  };

  VideoInfo withDuration(Duration value) => VideoInfo(
    duration: value,
    width: width,
    height: height,
    rotation: rotation,
    bitrate: bitrate,
    hasAudio: hasAudio,
    mime: mime,
    title: title,
    frameCount: frameCount,
    colorTransfer: colorTransfer,
  );
}

/// One local video known to PORTA. [reference] is the identity shared with
/// Favorites, collections, playlists, history and saved positions.
class VideoItem {
  const VideoItem({
    required this.reference,
    required this.details,
    this.folder,
    this.volume,
    this.modified,
    this.info = VideoInfo.empty,
    this.customTitle,
  });

  factory VideoItem.fromLibraryFile(LibraryFile file) =>
      VideoItem(reference: file.reference, details: file.details);

  final Uri reference;
  final FileDetails details;
  final String? folder;
  final String? volume;
  final DateTime? modified;
  final VideoInfo info;

  /// A display title the viewer set in PORTA. The file is not changed.
  final String? customTitle;

  String get filename => details.name;

  /// The viewer's title, then the filename without its extension. The title
  /// tag inside a video is often someone else's (a site's name, another
  /// language), so it only appears among the file's details.
  String get title {
    if (customTitle case final custom?) return custom;
    final dot = filename.lastIndexOf('.');
    return dot > 0 ? filename.substring(0, dot) : filename;
  }

  String? get format => details.extension?.toUpperCase();
  Duration? get duration => info.duration;

  bool? get portrait {
    final width = info.displayWidth;
    final height = info.displayHeight;
    if (width == null || height == null) return null;
    return height > width;
  }

  /// A resolution label from reported dimensions only.
  String? get resolutionLabel =>
      resolutionName(info.displayWidth, info.displayHeight);

  LibraryFile get libraryFile => LibraryFile(reference, details);

  VideoItem copyWith({
    VideoInfo? info,
    String? customTitle,
    bool clearTitle = false,
  }) => VideoItem(
    reference: reference,
    details: details,
    folder: folder,
    volume: volume,
    modified: modified,
    info: info ?? this.info,
    customTitle: clearTitle ? null : customTitle ?? this.customTitle,
  );

  /// This video after its file was renamed or moved to [to].
  VideoItem movedTo(Uri to) => VideoItem(
    reference: to,
    details: details.copyWithName(to.pathSegments.last),
    folder: folder == null || to.scheme != 'file'
        ? folder
        : File.fromUri(to).parent.path,
    volume: volume,
    modified: modified,
    info: info,
    customTitle: customTitle,
  );

  @override
  bool operator ==(Object other) =>
      other is VideoItem && other.reference == reference;

  @override
  int get hashCode => reference.hashCode;
}

/// Names a resolution by its shorter side, so portrait and landscape videos of
/// the same quality get the same label.
String? resolutionName(int? width, int? height) {
  if (width == null || height == null || width <= 0 || height <= 0) return null;
  final short = width < height ? width : height;
  final long = width < height ? height : width;
  if (short >= 2000 || long >= 3800) return '4K';
  if (short >= 1400) return '1440p';
  if (short >= 1000) return '1080p';
  if (short >= 700) return '720p';
  if (short >= 470) return '480p';
  return 'SD';
}

/// The viewer's progress through a video.
enum WatchState { unwatched, inProgress, watched }
