import 'audio_track.dart';

/// The most duplicate groups PORTA lists, so a very large library cannot
/// produce an unbounded screen.
const maxDuplicateGroups = 200;

/// Two copies of one recording differ by less than this in length (encoders
/// add or trim a little silence).
const _durationTolerance = Duration(seconds: 2);

/// Tracks that are probably the same recording stored more than once.
class DuplicateGroup {
  const DuplicateGroup({
    required this.title,
    required this.artist,
    required this.tracks,
  });

  /// The title and artist of the first copy, as the listener sees them.
  final String title;
  final String artist;
  final List<AudioTrack> tracks;
}

/// Finds probable duplicates among [tracks].
///
/// Tracks match when their title and artist are equal after ignoring case,
/// spaces and punctuation, and their lengths are within two seconds. Two
/// untagged tracks (artist unknown) match only when both lengths are known,
/// because titles such as "Intro" are otherwise far too common. A tagged
/// artist may match a copy whose length is not known yet.
///
/// This is a hint, not proof: nothing is changed or deleted, and a live and a
/// studio version of one song are kept apart by their lengths.
List<DuplicateGroup> findDuplicateGroups(Iterable<AudioTrack> tracks) {
  final buckets = <String, List<AudioTrack>>{};
  final seen = <Uri>{};
  for (final track in tracks) {
    if (!seen.add(track.reference)) continue;
    final title = _normalize(track.title);
    if (title.isEmpty) continue;
    final artist = track.tags.artist == null
        ? ''
        : _normalize(track.tags.artist!);
    (buckets['$title|$artist'] ??= []).add(track);
  }

  final groups = <DuplicateGroup>[];
  for (final MapEntry(:key, value: bucket) in buckets.entries) {
    if (bucket.length < 2) continue;
    final artistKnown = !key.endsWith('|');
    final known = [
      for (final track in bucket)
        if (track.duration != null) track,
    ]..sort((a, b) => a.duration!.compareTo(b.duration!));
    final unknown = [
      for (final track in bucket)
        if (track.duration == null) track,
    ];

    final clusters = <List<AudioTrack>>[];
    for (final track in known) {
      final cluster = clusters.isEmpty ? null : clusters.last;
      if (cluster != null &&
          track.duration! - cluster.first.duration! <= _durationTolerance) {
        cluster.add(track);
      } else {
        clusters.add([track]);
      }
    }
    if (artistKnown && unknown.isNotEmpty) {
      if (clusters.isEmpty) {
        clusters.add([...unknown]);
      } else {
        // Attach to the largest cluster, the likeliest original.
        final largest = clusters.reduce((a, b) => b.length > a.length ? b : a);
        largest.addAll(unknown);
      }
    }

    for (final cluster in clusters) {
      if (cluster.length < 2) continue;
      groups.add(
        DuplicateGroup(
          title: cluster.first.title,
          artist: cluster.first.artist,
          tracks: cluster,
        ),
      );
    }
  }

  groups.sort((a, b) {
    final bySize = b.tracks.length.compareTo(a.tracks.length);
    if (bySize != 0) return bySize;
    return a.title.toLowerCase().compareTo(b.title.toLowerCase());
  });
  if (groups.length > maxDuplicateGroups) {
    groups.removeRange(maxDuplicateGroups, groups.length);
  }
  return groups;
}

/// How many songs are extra look-alikes, and their size. One of each group is
/// not counted.
({int files, int bytes}) duplicateGain(Iterable<AudioTrack> tracks) {
  final extra = [
    for (final group in findDuplicateGroups(tracks)) ...group.tracks.skip(1),
  ];
  return (
    files: extra.length,
    bytes: extra.fold(0, (sum, t) => sum + (t.details.byteLength ?? 0)),
  );
}

String _normalize(String value) =>
    value.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '');
