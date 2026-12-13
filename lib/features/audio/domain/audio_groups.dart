import '../../device_library/device_library.dart'
    show DeviceVolume, StorageVolumeKind;
import 'audio_track.dart';

String _fold(String value) => value.trim().toLowerCase();

int compareText(String a, String b) {
  final folded = _fold(a).compareTo(_fold(b));
  return folded != 0 ? folded : a.compareTo(b);
}

/// Orders album tracks by disc, then track number, then title.
int compareAlbumOrder(AudioTrack a, AudioTrack b) {
  final disc = (a.tags.disc ?? 1).compareTo(b.tags.disc ?? 1);
  if (disc != 0) return disc;
  final track = (a.tags.track ?? 1 << 20).compareTo(b.tags.track ?? 1 << 20);
  if (track != 0) return track;
  return compareText(a.title, b.title);
}

Duration? knownDuration(Iterable<AudioTrack> tracks) {
  var total = Duration.zero;
  var known = false;
  for (final track in tracks) {
    if (track.duration case final duration?) {
      total += duration;
      known = true;
    }
  }
  return known ? total : null;
}

class AlbumGroup {
  AlbumGroup._(this.key, this.title, this.artist, this.tracks);

  /// Stable identity used for navigation and selection.
  final String key;
  final String title;
  final String artist;
  final List<AudioTrack> tracks;

  bool get unknown => title == AudioTrack.unknownAlbum;

  int? get year {
    for (final track in tracks) {
      if (track.tags.year case final year?) return year;
    }
    return null;
  }

  /// The first track with embedded artwork, used as the album cover.
  AudioTrack? get artworkTrack {
    for (final track in tracks) {
      if (track.tags.hasArtwork) return track;
    }
    return null;
  }

  Set<int> get discs => {for (final track in tracks) track.tags.disc ?? 1};
  Duration? get duration => knownDuration(tracks);
  DateTime? get newest => tracks
      .map((track) => track.modified)
      .whereType<DateTime>()
      .fold<DateTime?>(null, (a, b) => a == null || b.isAfter(a) ? b : a);
}

/// Groups tracks into albums.
///
/// Album names alone are not unique, so the grouping key also uses the album
/// artist. Without an album artist, tracks that share an album name and a
/// folder form one album, which keeps untagged compilations together without
/// merging unrelated albums that happen to share a title.
List<AlbumGroup> groupAlbums(Iterable<AudioTrack> tracks) {
  final groups = <String, List<AudioTrack>>{};
  for (final track in tracks) {
    final album = track.tags.album;
    final String key;
    if (album == null) {
      key = '\u0000unknown';
    } else if (track.tags.albumArtist case final albumArtist?) {
      key = '${_fold(album)}\u0000a:${_fold(albumArtist)}';
    } else if (track.folder case final folder?) {
      key = '${_fold(album)}\u0000f:$folder';
    } else {
      key = '${_fold(album)}\u0000r:${_fold(track.artist)}';
    }
    groups.putIfAbsent(key, () => []).add(track);
  }
  return [
    for (final MapEntry(:key, value: members) in groups.entries)
      AlbumGroup._(
        key,
        members.first.tags.album ?? AudioTrack.unknownAlbum,
        _albumArtist(members),
        members..sort(compareAlbumOrder),
      ),
  ]..sort((a, b) {
    if (a.unknown != b.unknown) return a.unknown ? 1 : -1;
    return compareText(a.title, b.title);
  });
}

String _albumArtist(List<AudioTrack> tracks) {
  if (tracks.first.tags.albumArtist case final artist?) return artist;
  final artists = {for (final track in tracks) track.artist};
  return artists.length == 1 ? artists.single : 'Various artists';
}

class ArtistGroup {
  ArtistGroup._(this.name, this.tracks);

  final String name;
  final List<AudioTrack> tracks;

  bool get unknown => name == AudioTrack.unknownArtist;
  int get albumCount => tracks
      .map((track) => track.tags.album)
      .whereType<String>()
      .toSet()
      .length;
}

/// Groups tracks by each of their artists. A track tagged "A; B" appears
/// under both artists. Untagged tracks stay reachable under Unknown artist.
List<ArtistGroup> groupArtists(Iterable<AudioTrack> tracks) {
  final groups = <String, (String, List<AudioTrack>)>{};
  for (final track in tracks) {
    final names = splitTagValues(track.tags.artist);
    for (final name in names.isEmpty ? [AudioTrack.unknownArtist] : names) {
      groups.putIfAbsent(_fold(name), () => (name, [])).$2.add(track);
    }
  }
  return [
    for (final (name, members) in groups.values)
      ArtistGroup._(
        name,
        members..sort((a, b) => compareText(a.title, b.title)),
      ),
  ]..sort((a, b) {
    if (a.unknown != b.unknown) return a.unknown ? 1 : -1;
    return compareText(a.name, b.name);
  });
}

class GenreGroup {
  GenreGroup._(this.name, this.tracks);

  static const none = 'No genre';

  final String name;
  final List<AudioTrack> tracks;

  bool get unknown => name == none;
}

/// Groups tracks by their genre tags. PORTA never guesses a genre, so
/// untagged tracks are listed together under [GenreGroup.none].
List<GenreGroup> groupGenres(Iterable<AudioTrack> tracks) {
  final groups = <String, (String, List<AudioTrack>)>{};
  for (final track in tracks) {
    final names = splitTagValues(track.tags.genre, slash: true);
    for (final name in names.isEmpty ? [GenreGroup.none] : names) {
      groups.putIfAbsent(_fold(name), () => (name, [])).$2.add(track);
    }
  }
  return [
    for (final (name, members) in groups.values)
      GenreGroup._(
        name,
        members..sort((a, b) => compareText(a.title, b.title)),
      ),
  ]..sort((a, b) {
    if (a.unknown != b.unknown) return a.unknown ? 1 : -1;
    return compareText(a.name, b.name);
  });
}

/// One folder in the audio-focused folder tree used by Explore.
class AudioFolder {
  AudioFolder._(this.path, this.name, this.volume);

  final String path;
  final String name;
  final String? volume;
  final List<AudioFolder> folders = [];
  final List<AudioTrack> tracks = [];

  /// Number of audio files in this folder and every folder below it.
  int get totalTracks =>
      tracks.length +
      folders.fold<int>(0, (total, folder) => total + folder.totalTracks);
}

/// Separates a path into its parent folder and name. Handles both `/` and
/// `\` because Android, Linux and Windows paths reach this code.
(String?, String) splitPath(String path) {
  final trimmed = path.length > 1 && (path.endsWith('/') || path.endsWith(r'\'))
      ? path.substring(0, path.length - 1)
      : path;
  final index = trimmed.lastIndexOf(RegExp(r'[/\\]'));
  if (index < 0) return (null, trimmed);
  final parent = index == 0
      ? trimmed.substring(0, 1)
      : trimmed.substring(0, index);
  return (parent, trimmed.substring(index + 1));
}

/// Builds one root folder per storage volume from the folders that contain
/// audio. Each root is the deepest folder shared by that volume's audio, and
/// only folders that contain audio, or lead to it, are included.
List<AudioFolder> buildFolderTree(Iterable<AudioTrack> tracks) {
  final byVolume = <String?, List<AudioTrack>>{};
  for (final track in tracks) {
    if (track.folder == null) continue;
    byVolume.putIfAbsent(track.volume, () => []).add(track);
  }
  final roots = <AudioFolder>[];
  for (final MapEntry(key: volume, value: members) in byVolume.entries) {
    final rootPath = _commonFolder(members.map((track) => track.folder!));
    final (_, rootName) = splitPath(rootPath);
    final root = AudioFolder._(
      rootPath,
      volume ?? (rootName.isEmpty ? 'Storage' : rootName),
      volume,
    );
    final nodes = <String, AudioFolder>{rootPath: root};
    AudioFolder node(String path) {
      if (nodes[path] case final existing?) return existing;
      final (parent, name) = splitPath(path);
      final created = AudioFolder._(path, name.isEmpty ? path : name, volume);
      nodes[path] = created;
      // Stop at the root, including paths with no shared ancestor.
      final owner =
          parent == null || parent == path || !_within(parent, rootPath)
          ? root
          : node(parent);
      owner.folders.add(created);
      return created;
    }

    for (final track in members) {
      node(track.folder!).tracks.add(track);
    }
    _sortFolder(root);
    roots.add(root);
  }
  return roots..sort((a, b) => compareText(a.name, b.name));
}

void _sortFolder(AudioFolder folder) {
  folder.folders.sort((a, b) => compareText(a.name, b.name));
  folder.tracks.sort((a, b) => compareText(a.filename, b.filename));
  folder.folders.forEach(_sortFolder);
}

String _commonFolder(Iterable<String> folders) {
  String? common;
  for (final folder in folders) {
    if (common == null) {
      common = folder;
      continue;
    }
    while (common != null && !_within(folder, common)) {
      final (parent, _) = splitPath(common);
      common = parent == common ? null : parent;
    }
    // Folders on different drives have no shared ancestor.
    if (common == null) return '';
  }
  return common ?? '';
}

/// One folder that directly contains audio tracks.
class AudioMusicFolder {
  const AudioMusicFolder({
    required this.path,
    required this.name,
    required this.relativePath,
    required this.volume,
    required this.tracks,
  });

  final String path;
  final String name;
  final String relativePath;
  final String? volume;
  final List<AudioTrack> tracks;

  int get trackCount => tracks.length;
}

/// Music folders grouped under one physical storage location.
class AudioStorageFolderSection {
  const AudioStorageFolderSection({
    required this.label,
    required this.kind,
    required this.folders,
  });

  final String label;
  final StorageVolumeKind? kind;
  final List<AudioMusicFolder> folders;
}

/// Groups all music-containing folders by storage location: Internal storage
/// first, then SD card (when available), then connected drives or fallback
/// library folders.
List<AudioStorageFolderSection> groupFoldersByStorage(
  Iterable<AudioTrack> tracks, {
  List<DeviceVolume> volumes = const [],
}) {
  final buckets = <(String?, String), List<AudioTrack>>{};
  for (final track in tracks) {
    final folder = track.folder;
    if (folder == null || folder.isEmpty) continue;
    buckets.putIfAbsent((track.volume, folder), () => []).add(track);
  }
  if (buckets.isEmpty) return const [];

  DeviceVolume? matchVolume(String folderPath, String? volumeName) {
    DeviceVolume? byPrefix;
    var bestLen = -1;
    for (final volume in volumes) {
      if (volume.id.startsWith('/') &&
          _within(folderPath, volume.id) &&
          volume.id.length > bestLen) {
        byPrefix = volume;
        bestLen = volume.id.length;
      }
      final uriPath = volume.rootUri?.scheme == 'file'
          ? volume.rootUri!.toFilePath()
          : null;
      if (uriPath != null &&
          _within(folderPath, uriPath) &&
          uriPath.length > bestLen) {
        byPrefix = volume;
        bestLen = uriPath.length;
      }
    }
    if (byPrefix != null) return byPrefix;
    if (volumeName == null || volumeName.isEmpty) return null;
    for (final volume in volumes) {
      if (volume.name == volumeName) return volume;
    }
    return null;
  }

  StorageVolumeKind? inferKind(String? volumeName) {
    final lower = volumeName?.toLowerCase();
    if (lower == null || lower.isEmpty) return null;
    if (lower.contains('internal') ||
        lower.contains('primary') ||
        lower.contains('shared storage')) {
      return StorageVolumeKind.internal;
    }
    if (lower.contains('usb') ||
        lower.contains('otg') ||
        lower.contains('mass storage') ||
        lower.contains('flash') ||
        (lower.contains('drive') && !lower.contains('sd'))) {
      return StorageVolumeKind.connected;
    }
    if (lower.contains('sd')) return StorageVolumeKind.sdCard;
    return StorageVolumeKind.connected;
  }

  String sectionLabel(
    DeviceVolume? volume,
    StorageVolumeKind? kind,
    String? raw,
  ) {
    if (kind == StorageVolumeKind.internal) return 'Internal storage';
    if (kind == StorageVolumeKind.sdCard) {
      final name = volume?.name.trim() ?? raw?.trim() ?? '';
      if (name.isEmpty) return 'SD card';
      return name.toLowerCase().contains('sd') ? name : 'SD card ($name)';
    }
    if (volume != null && volume.name.trim().isNotEmpty) {
      return volume.name.trim();
    }
    if (raw != null && raw.trim().isNotEmpty) return raw.trim();
    return 'Music folders';
  }

  final sections =
      <
        String,
        ({
          String label,
          StorageVolumeKind? kind,
          int order,
          String? volumeRoot,
          List<(String path, String? volume, List<AudioTrack> tracks)>
          rawFolders,
        })
      >{};

  for (final MapEntry(key: (volumeName, path), value: members)
      in buckets.entries) {
    final matched = matchVolume(path, volumeName);
    final kind = matched?.kind ?? inferKind(volumeName);
    final order = switch (kind) {
      StorageVolumeKind.internal => 0,
      StorageVolumeKind.sdCard => 1,
      StorageVolumeKind.connected => 2,
      null => 3,
    };
    final label = sectionLabel(matched, kind, volumeName);
    final sectionKey = matched != null
        ? 'v:${kind?.name}:${matched.id}'
        : 'n:${kind?.name}:$label';
    final root = matched != null
        ? (matched.id.startsWith('/')
              ? matched.id
              : (matched.rootUri?.scheme == 'file'
                    ? matched.rootUri!.toFilePath()
                    : null))
        : null;
    final entry = sections.putIfAbsent(
      sectionKey,
      () => (
        label: label,
        kind: kind,
        order: order,
        volumeRoot: root,
        rawFolders: [],
      ),
    );
    entry.rawFolders.add((path, volumeName, members));
  }

  String trimSlash(String value) {
    var result = value;
    while (result.length > 1 &&
        (result.endsWith('/') || result.endsWith(r'\'))) {
      result = result.substring(0, result.length - 1);
    }
    return result;
  }

  String relativeToRoot(String path, String root, String fallbackName) {
    final cleanPath = trimSlash(path);
    final cleanRoot = trimSlash(root);
    if (cleanRoot.isEmpty || !_within(cleanPath, cleanRoot)) {
      return fallbackName;
    }
    if (cleanPath == cleanRoot) return fallbackName;
    var rest = cleanPath.substring(cleanRoot.length);
    if (rest.startsWith('/') || rest.startsWith(r'\')) {
      rest = rest.substring(1);
    }
    return rest.isEmpty ? fallbackName : rest.replaceAll(r'\', '/');
  }

  final built = <({int order, AudioStorageFolderSection section})>[];
  for (final entry in sections.values) {
    final fallbackRoot =
        entry.volumeRoot ??
        _commonFolder(entry.rawFolders.map((item) => item.$1));
    final folders = <AudioMusicFolder>[];
    for (final (path, volumeName, members) in entry.rawFolders) {
      final (_, leaf) = splitPath(path);
      final name = leaf.isEmpty ? path : leaf;
      final relative = relativeToRoot(path, fallbackRoot, name);
      final sortedTracks = List<AudioTrack>.of(members)
        ..sort((a, b) => compareText(a.title, b.title));
      folders.add(
        AudioMusicFolder(
          path: path,
          name: name,
          relativePath: relative,
          volume: volumeName,
          tracks: List.unmodifiable(sortedTracks),
        ),
      );
    }
    folders.sort((a, b) {
      final byName = compareText(a.name, b.name);
      return byName != 0 ? byName : compareText(a.relativePath, b.relativePath);
    });
    built.add((
      order: entry.order,
      section: AudioStorageFolderSection(
        label: entry.label,
        kind: entry.kind,
        folders: List.unmodifiable(folders),
      ),
    ));
  }

  built.sort((a, b) {
    final byOrder = a.order.compareTo(b.order);
    return byOrder != 0
        ? byOrder
        : compareText(a.section.label, b.section.label);
  });
  return List.unmodifiable([for (final item in built) item.section]);
}

bool _within(String path, String folder) {
  if (path == folder) return true;
  if (folder.endsWith('/') || folder.endsWith(r'\')) {
    return path.startsWith(folder);
  }
  return path.startsWith('$folder/') || path.startsWith('$folder\\');
}
