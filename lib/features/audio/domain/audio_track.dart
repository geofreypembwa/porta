import 'dart:io';

import '../../files/file_details.dart';
import '../../library/local_library.dart';

/// Embedded tags read from an audio file. Every field is optional because
/// PORTA never invents metadata that the file does not contain.
class AudioTags {
  const AudioTags({
    this.title,
    this.artist,
    this.album,
    this.albumArtist,
    this.composer,
    this.genre,
    this.year,
    this.track,
    this.disc,
    this.lyrics,
    this.hasArtwork = false,
    this.replayGainTrackDb,
    this.replayGainAlbumDb,
  });

  static const empty = AudioTags();

  final String? title;
  final String? artist;
  final String? album;
  final String? albumArtist;
  final String? composer;
  final String? genre;
  final int? year;
  final int? track;
  final int? disc;
  final String? lyrics;
  final bool hasArtwork;
  final double? replayGainTrackDb;
  final double? replayGainAlbumDb;

  bool get isEmpty =>
      title == null &&
      artist == null &&
      album == null &&
      albumArtist == null &&
      composer == null &&
      genre == null &&
      year == null &&
      track == null &&
      disc == null &&
      lyrics == null &&
      !hasArtwork &&
      replayGainTrackDb == null &&
      replayGainAlbumDb == null;

  static AudioTags? decode(Object? value) {
    if (value is! Map<String, dynamic>) return null;
    String? text(String key) => switch (value[key]) {
      final String text when text.isNotEmpty => text,
      _ => null,
    };
    int? number(String key) => switch (value[key]) {
      final int number when number > 0 => number,
      _ => null,
    };
    double? decibels(String key) => switch (value[key]) {
      final num db => db.toDouble().clamp(-30.0, 30.0),
      _ => null,
    };
    return AudioTags(
      title: text('title'),
      artist: text('artist'),
      album: text('album'),
      albumArtist: text('albumArtist'),
      composer: text('composer'),
      genre: text('genre'),
      year: number('year'),
      track: number('track'),
      disc: number('disc'),
      lyrics: text('lyrics'),
      hasArtwork: value['art'] == true,
      replayGainTrackDb: decibels('rgTrack'),
      replayGainAlbumDb: decibels('rgAlbum'),
    );
  }

  /// These tags with every value set in [override] replacing the file's.
  AudioTags overriddenBy(AudioTags override) => AudioTags(
    title: override.title ?? title,
    artist: override.artist ?? artist,
    album: override.album ?? album,
    albumArtist: override.albumArtist ?? albumArtist,
    composer: override.composer ?? composer,
    genre: override.genre ?? genre,
    year: override.year ?? year,
    track: override.track ?? track,
    disc: override.disc ?? disc,
    lyrics: lyrics,
    hasArtwork: hasArtwork,
    replayGainTrackDb: replayGainTrackDb,
    replayGainAlbumDb: replayGainAlbumDb,
  );

  Map<String, Object?> toJson() => {
    if (title != null) 'title': title,
    if (artist != null) 'artist': artist,
    if (album != null) 'album': album,
    if (albumArtist != null) 'albumArtist': albumArtist,
    if (composer != null) 'composer': composer,
    if (genre != null) 'genre': genre,
    if (year != null) 'year': year,
    if (track != null) 'track': track,
    if (disc != null) 'disc': disc,
    if (lyrics != null) 'lyrics': lyrics,
    if (hasArtwork) 'art': true,
    if (replayGainTrackDb != null) 'rgTrack': replayGainTrackDb,
    if (replayGainAlbumDb != null) 'rgAlbum': replayGainAlbumDb,
  };
}

/// One local audio file known to PORTA, with its tags when they are known.
///
/// [reference] is the stable identity used by the queue, playlists, history
/// and Favorites. It is the same URI the rest of PORTA stores.
class AudioTrack {
  const AudioTrack({
    required this.reference,
    required this.details,
    this.folder,
    this.volume,
    this.modified,
    this.tags = AudioTags.empty,
    this.duration,
  });

  factory AudioTrack.fromLibraryFile(LibraryFile file) =>
      AudioTrack(reference: file.reference, details: file.details);

  static const unknownArtist = 'Unknown artist';
  static const unknownAlbum = 'Unknown album';

  final Uri reference;
  final FileDetails details;

  /// The containing folder path, when the source exposes one.
  final String? folder;

  /// The storage volume label, such as "Internal storage" or an SD card name.
  final String? volume;
  final DateTime? modified;
  final AudioTags tags;
  final Duration? duration;

  String get filename => details.name;

  /// True when this entry is a video file used as a music video.
  bool get isVideo => details.category == FileCategory.videos;

  /// The embedded title, or the filename without its extension.
  String get title {
    if (tags.title case final title?) return title;
    final name = details.name;
    final dot = name.lastIndexOf('.');
    return dot > 0 ? name.substring(0, dot) : name;
  }

  String get artist => tags.artist ?? unknownArtist;
  String get album => tags.album ?? unknownAlbum;

  /// The artist used for album grouping: album artist first, then artist.
  String get albumArtist => tags.albumArtist ?? tags.artist ?? unknownArtist;

  String? get format => details.extension?.toUpperCase();

  LibraryFile get libraryFile => LibraryFile(reference, details);

  AudioTrack withTags(AudioTags tags, {Duration? duration}) => AudioTrack(
    reference: reference,
    details: details,
    folder: folder,
    volume: volume,
    modified: modified,
    tags: tags,
    duration: duration ?? this.duration,
  );

  /// This song after its file was renamed or moved to [to].
  AudioTrack movedTo(Uri to) {
    final parts = to.pathSegments;
    return AudioTrack(
      reference: to,
      details: details.copyWithName(parts.last),
      // Written the way the library lists folders, or grouping would split.
      folder: folder == null || to.scheme != 'file'
          ? folder
          : File.fromUri(to).parent.path,
      volume: volume,
      modified: modified,
      tags: tags,
      duration: duration,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is AudioTrack && other.reference == reference;

  @override
  int get hashCode => reference.hashCode;
}

/// Splits a multi-value tag such as "Rock; Pop" into its distinct values.
///
/// ID3v2.4 separates values with NUL and many taggers use semicolons. A slash
/// is only a separator when [slash] is set, because artist names such as
/// "AC/DC" contain one. Genre lists commonly use "Rock/Pop".
List<String> splitTagValues(String? value, {bool slash = false}) {
  if (value == null) return const [];
  final separator = slash ? RegExp(r'[;/\u0000]') : RegExp(r'[;\u0000]');
  return {
    for (final part in value.split(separator))
      if (part.trim().isNotEmpty) part.trim(),
  }.toList();
}
