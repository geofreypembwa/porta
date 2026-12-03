import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:porta/features/audio/domain/audio_groups.dart';
import 'package:porta/features/audio/domain/audio_track.dart';
import 'package:porta/features/audio/domain/lyrics.dart';
import 'package:porta/features/audio/domain/m3u.dart';
import 'package:porta/features/audio/presentation/library_folders_view.dart';
import 'package:porta/features/device_library/device_library.dart';
import 'package:porta/features/media/play_queue.dart';
import 'package:porta/features/files/file_details.dart';

AudioTrack track(
  String name, {
  String? title,
  String? artist,
  String? album,
  String? albumArtist,
  String? genre,
  int? number,
  int? disc,
  String? folder,
  String? volume,
}) => AudioTrack(
  reference: Uri.file('/music/${folder ?? 'x'}/$name'),
  details: FileDetails(name: name),
  folder: folder,
  volume: volume,
  tags: AudioTags(
    title: title,
    artist: artist,
    album: album,
    albumArtist: albumArtist,
    genre: genre,
    track: number,
    disc: disc,
  ),
);

List<String> names(Iterable<QueueEntry<AudioTrack>> entries) => [
  for (final entry in entries) entry.track.filename,
];

void main() {
  group('PlayQueue', () {
    final tracks = [for (final name in 'abcde'.split('')) track('$name.mp3')];

    test('replace starts at the chosen track', () {
      final queue = PlayQueue<AudioTrack>()..replace(tracks, start: 2);
      expect(queue.index, 2);
      expect(queue.current!.track.filename, 'c.mp3');
      expect(names(queue.upcoming), ['d.mp3', 'e.mp3']);
    });

    test('next and previous follow repeat modes', () {
      final queue = PlayQueue<AudioTrack>()..replace(tracks, start: 4);
      expect(queue.automaticNext, isNull);
      expect(queue.manualNext, isNull);
      queue.repeat = QueueRepeat.all;
      expect(queue.automaticNext, 0);
      expect(queue.manualNext, 0);
      queue.repeat = QueueRepeat.one;
      expect(queue.automaticNext, 4, reason: 'repeat one replays the track');
      expect(queue.manualNext, 0, reason: 'Next still moves on');
      queue.jump(0);
      queue.repeat = QueueRepeat.off;
      expect(queue.manualPrevious, isNull);
      queue.repeat = QueueRepeat.all;
      expect(queue.manualPrevious, 4);
    });

    test('shuffle keeps the current track first and restores order', () {
      final queue = PlayQueue<AudioTrack>(random: Random(7))
        ..replace(tracks, start: 2);
      queue.setShuffle(true);
      expect(queue.shuffled, isTrue);
      expect(queue.index, 0);
      expect(queue.current!.track.filename, 'c.mp3');
      expect(names(queue.entries).toSet(), {
        for (final t in tracks) t.filename,
      });
      queue.jump(3);
      final playing = queue.current!.id;
      queue.setShuffle(false);
      expect(names(queue.entries), [for (final t in tracks) t.filename]);
      expect(queue.current!.id, playing);
    });

    test('additions while shuffled survive turning shuffle off', () {
      final queue = PlayQueue<AudioTrack>(random: Random(1))
        ..replace(tracks.take(3).toList());
      queue.setShuffle(true);
      queue.append([track('z.mp3')]);
      queue.playNext([track('y.mp3')]);
      expect(queue.entries[1].track.filename, 'y.mp3');
      queue.setShuffle(false);
      expect(names(queue.entries), [
        'a.mp3',
        'y.mp3',
        'b.mp3',
        'c.mp3',
        'z.mp3',
      ]);
    });

    test('duplicates are separate entries', () {
      final queue = PlayQueue<AudioTrack>()..replace([tracks[0], tracks[0]]);
      expect(queue.entries[0].id, isNot(queue.entries[1].id));
      queue.removeAt(1);
      expect(queue.length, 1);
      expect(queue.current!.track.filename, 'a.mp3');
    });

    test('move keeps the same entry current', () {
      final queue = PlayQueue<AudioTrack>()..replace(tracks, start: 1);
      final current = queue.current!.id;
      queue.move(1, 4);
      expect(queue.current!.id, current);
      expect(queue.index, 4);
      queue.move(0, 4);
      expect(queue.current!.id, current);
      expect(queue.index, 3);
    });

    test('insertAt before the current entry shifts the index', () {
      final queue = PlayQueue<AudioTrack>()..replace(tracks, start: 2);
      queue.insertAt(0, track('new.mp3'));
      expect(queue.index, 3);
      expect(queue.current!.track.filename, 'c.mp3');
    });

    test('removing entries adjusts the current position', () {
      final queue = PlayQueue<AudioTrack>()..replace(tracks, start: 2);
      expect(queue.removeAt(0), isFalse);
      expect(queue.current!.track.filename, 'c.mp3');
      expect(queue.removeAt(queue.index), isTrue);
      expect(queue.current!.track.filename, 'd.mp3');
      queue.jump(queue.length - 1);
      expect(queue.removeAt(queue.index), isTrue);
      expect(queue.current!.track.filename, 'd.mp3');
      queue
        ..removeAt(0)
        ..removeAt(0);
      expect(queue.isEmpty, isTrue);
      expect(queue.index, -1);
    });

    test('clearUpcoming keeps played and current entries', () {
      final queue = PlayQueue<AudioTrack>()..replace(tracks, start: 1);
      queue.clearUpcoming();
      expect(names(queue.entries), ['a.mp3', 'b.mp3']);
      expect(queue.manualNext, isNull);
    });

    test('playNext and append start an empty queue', () {
      final queue = PlayQueue<AudioTrack>()..append([tracks[0]]);
      expect(queue.current!.track.filename, 'a.mp3');
      queue.clear();
      queue.playNext([tracks[1]]);
      expect(queue.current!.track.filename, 'b.mp3');
    });
  });

  group('Lyrics', () {
    test('parses synchronized LRC with offsets and repeated tags', () {
      final lyrics = parseLyrics('''
[ar:Someone]
[offset:+500]
[00:01.00]First
[00:03.50][00:10.00]Chorus
[00:05.250]Third
''');
      expect(lyrics.synced, isTrue);
      expect(
        [for (final line in lyrics.lines) line.text],
        ['First', 'Chorus', 'Third', 'Chorus'],
      );
      expect(lyrics.lines.first.time, const Duration(milliseconds: 500));
      expect(lyrics.lineAt(Duration.zero), -1);
      expect(lyrics.lineAt(const Duration(seconds: 3)), 1);
      expect(lyrics.lineAt(const Duration(minutes: 1)), 3);
    });

    test('keeps text without timestamps as plain lyrics', () {
      final lyrics = parseLyrics('\nVerse one\n[Chorus]\nLine\n\n');
      expect(lyrics.synced, isFalse);
      expect(
        [for (final line in lyrics.lines) line.text],
        ['Verse one', '[Chorus]', 'Line'],
      );
      expect(lyrics.lineAt(const Duration(seconds: 5)), -1);
    });

    test('an adjustment shifts every line', () {
      final lyrics = parseLyrics(
        '[00:02.00]A',
        adjust: const Duration(seconds: 1),
      );
      expect(lyrics.lines.single.time, const Duration(seconds: 1));
    });
  });

  group('Grouping', () {
    test('albums with the same title but different artists stay apart', () {
      final albums = groupAlbums([
        track('1.mp3', album: 'Greatest Hits', albumArtist: 'A'),
        track('2.mp3', album: 'Greatest Hits', albumArtist: 'B'),
        track('3.mp3', album: 'greatest hits', albumArtist: 'a'),
      ]);
      expect(albums, hasLength(2));
      expect(
        albums.map((album) => album.tracks.length),
        unorderedEquals([2, 1]),
      );
    });

    test('an untagged compilation in one folder stays one album', () {
      final albums = groupAlbums([
        track('1.mp3', album: 'Mix', artist: 'A', folder: 'mix', number: 2),
        track('2.mp3', album: 'Mix', artist: 'B', folder: 'mix', number: 1),
      ]);
      expect(albums.single.artist, 'Various artists');
      expect(albums.single.tracks.first.filename, '2.mp3');
    });

    test('album tracks sort by disc then track number', () {
      final album = groupAlbums([
        track('a.mp3', album: 'X', albumArtist: 'Y', disc: 2, number: 1),
        track('b.mp3', album: 'X', albumArtist: 'Y', disc: 1, number: 2),
        track('c.mp3', album: 'X', albumArtist: 'Y', disc: 1, number: 1),
      ]).single;
      expect(album.tracks.map((t) => t.filename), ['c.mp3', 'b.mp3', 'a.mp3']);
      expect(album.discs, {1, 2});
    });

    test('unknown albums and artists sort last and stay reachable', () {
      final tracks = [
        track('1.mp3'),
        track('2.mp3', album: 'Zed', artist: 'Zed'),
      ];
      expect(groupAlbums(tracks).last.unknown, isTrue);
      final artists = groupArtists(tracks);
      expect(artists.last.name, AudioTrack.unknownArtist);
      expect(artists.last.tracks.single.filename, '1.mp3');
    });

    test(
      'multi-value artists and genres are split, names with slashes kept',
      () {
        final tracks = [
          track('1.mp3', artist: 'AC/DC; Guest', genre: 'Rock/Pop'),
          track('2.mp3', artist: 'Guest', genre: 'rock'),
        ];
        expect(groupArtists(tracks).map((artist) => artist.name), [
          'AC/DC',
          'Guest',
        ]);
        expect(groupArtists(tracks).last.tracks.length, 2);
        expect(groupGenres(tracks).map((genre) => genre.name), ['Pop', 'Rock']);
        expect(groupGenres([track('3.mp3')]).single.name, GenreGroup.none);
      },
    );

    test('folder tree has one root per volume with only audio folders', () {
      final roots = buildFolderTree([
        track(
          'a.mp3',
          folder: '/storage/emulated/0/Music/A',
          volume: 'Internal storage',
        ),
        track(
          'b.mp3',
          folder: '/storage/emulated/0/Music/B/Live',
          volume: 'Internal storage',
        ),
        track(
          'c.mp3',
          folder: '/storage/emulated/0/Music',
          volume: 'Internal storage',
        ),
        track('d.mp3', folder: '/storage/1234-5678/Audio', volume: 'SD card'),
        track('e.mp3'),
      ]);
      expect(roots.map((root) => root.name), ['Internal storage', 'SD card']);
      final internal = roots.first;
      expect(internal.path, '/storage/emulated/0/Music');
      expect(internal.tracks.single.filename, 'c.mp3');
      expect(internal.folders.map((folder) => folder.name), ['A', 'B']);
      expect(internal.folders.last.folders.single.name, 'Live');
      expect(internal.totalTracks, 3);
    });

    test('Library folders are flat and grouped by storage', () {
      final roots = buildFolderTree([
        track('a.mp3', folder: '/storage/emulated/0/Music/A', volume: 'Phone'),
        track('b.mp3', folder: '/storage/emulated/0/Music/B/Live'),
        track('c.mp3', folder: '/storage/emulated/0/Music', volume: 'Phone'),
        track('d.mp3', folder: '/storage/1234-ABCD/Audio'),
        track('e.mp3', folder: '/home/me/Music', volume: 'USB drive'),
      ]);
      // Only folders that hold audio directly, so B is left out but Live,
      // inside it, is listed.
      expect(
        audioFoldersIn(roots).map(folderLabel),
        containsAll(['Music', 'A', 'Live', 'Audio']),
      );
      expect(audioFoldersIn(roots).map(folderLabel), isNot(contains('B')));

      const mounted = [
        DeviceVolume(id: 'p', name: 'Phone', primary: true),
        DeviceVolume(id: 's', name: 'SanDisk', removable: true),
        DeviceVolume(id: 'u', name: 'USB drive', removable: true),
      ];
      AudioStorage of(String? volume, String path) =>
          storageOf(volume: volume, path: path, mounted: mounted);
      expect(of('Phone', '/x'), AudioStorage.internal);
      expect(of('SanDisk', '/x'), AudioStorage.sdCard);
      expect(of('USB drive', '/x'), AudioStorage.other);
      // Without a known volume, Android's mount paths decide.
      expect(of(null, '/storage/emulated/0/Music'), AudioStorage.internal);
      expect(of(null, '/storage/1234-ABCD/Audio'), AudioStorage.sdCard);
      expect(of('SD card', '/mnt/x'), AudioStorage.sdCard);
      expect(of(null, r'C:\Music'), AudioStorage.other);
    });

    test('splitPath handles Android and Windows paths', () {
      expect(splitPath('/storage/emulated/0'), ('/storage/emulated', '0'));
      expect(splitPath(r'C:\Music\Album'), (r'C:\Music', 'Album'));
      expect(splitPath('/'), ('/', ''));
    });
  });

  group('M3U', () {
    test('resolves relative entries and skips remote ones', () {
      final parsed = parseM3u(
        '#EXTM3U\n#EXTINF:120,Artist - Song\nsongs/one.mp3\n'
        '../two.flac\n/abs/three.ogg\nhttps://example.com/stream.mp3\n'
        'file:///x/four.wav\n',
        playlistPath: '/music/lists/mix.m3u8',
      );
      expect(parsed.skippedRemote, 1);
      expect(parsed.references.map((uri) => uri.path), [
        '/music/lists/songs/one.mp3',
        '/music/two.flac',
        '/abs/three.ogg',
        '/x/four.wav',
      ]);
    });

    test('resolves Windows playlists', () {
      final parsed = parseM3u(
        r'Disc 1\01.mp3'
        '\r\n'
        r'D:\Other\02.mp3',
        playlistPath: r'C:\Music\list.m3u',
      );
      expect(parsed.references.map((uri) => uri.toFilePath(windows: true)), [
        r'C:\Music\Disc 1\01.mp3',
        r'D:\Other\02.mp3',
      ]);
    });

    test('exports local files and counts other references', () {
      final (text, skipped) = formatM3u([
        AudioTrack(
          reference: Uri.file('/music/a.mp3'),
          details: const FileDetails(name: 'a.mp3'),
          tags: const AudioTags(title: 'Song', artist: 'Band'),
          duration: const Duration(seconds: 90),
        ),
        AudioTrack(
          reference: Uri.parse('content://provider/1'),
          details: const FileDetails(name: 'b.mp3'),
        ),
      ]);
      expect(skipped, 1);
      expect(LineSplitter.split(text).toList(), [
        '#EXTM3U',
        '#EXTINF:90,Band - Song',
        Uri.file('/music/a.mp3').toFilePath(),
      ]);
    });
  });

  test('track titles fall back to the filename without inventing tags', () {
    final untagged = AudioTrack(
      reference: Uri.file('/m/My Song.final.flac'),
      details: const FileDetails(name: 'My Song.final.flac'),
    );
    expect(untagged.title, 'My Song.final');
    expect(untagged.artist, AudioTrack.unknownArtist);
    expect(untagged.album, AudioTrack.unknownAlbum);
    expect(untagged.format, 'FLAC');
    final tags = const AudioTags(title: 'T', year: 1999, hasArtwork: true);
    expect(AudioTags.decode(tags.toJson())!.year, 1999);
    expect(AudioTags.decode({'year': 'x'})!.year, isNull);
  });
}
