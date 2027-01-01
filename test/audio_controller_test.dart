import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:porta/features/audio/data/audio_store.dart';
import 'package:porta/features/audio/data/json_file.dart';
import 'package:porta/features/audio/domain/audio_track.dart';
import 'package:porta/features/media/play_queue.dart';
import 'package:porta/features/media/media_coordinator.dart';
import 'package:porta/features/media/playback_session.dart';
import 'package:porta/features/audio/playback/audio_controller.dart';
import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/library/local_library.dart';

import 'support/fake_audio.dart';
import 'support/spy_coordinator.dart';
import 'support/test_file_access.dart';

AudioTrack song(String name, {String scheme = 'file'}) => AudioTrack(
  reference: scheme == 'file'
      ? Uri.file('/music/$name')
      : Uri.parse('$scheme://provider/$name'),
  details: FileDetails(name: name, byteLength: 10),
);

class Harness {
  Harness({
    Set<String> missing = const {},
    Set<String> damaged = const {},
    Duration? duration,
    MediaCoordinator? coordinator,
  }) {
    controller = AudioController(
      store: store,
      coordinator: coordinator,
      open: (track) async {
        opened.add(track.filename);
        if (missing.contains(track.filename)) return null;
        return SelectedFile(
          details: track.details,
          access: TestFileAccess(Uint8ListEmpty.value),
          reference: track.reference,
          releaseSelection: () async => released.add(track.filename),
        );
      },
      createPlayer: (file) {
        final player = FakePlayer(
          file,
          fail: damaged.contains(file.details.name),
          duration: duration ?? const Duration(minutes: 3),
        );
        players.add(player);
        return player;
      },
    );
  }

  final store = AudioStore();
  late final AudioController controller;
  final opened = <String>[];
  final released = <String>[];
  final players = <FakePlayer>[];

  FakePlayer get player => players.last;
  String? get current => controller.track?.filename;
}

abstract final class Uint8ListEmpty {
  static final value = Uint8List(0);
}

Future<void> settle() async {
  for (var i = 0; i < 5; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  final tracks = [song('a.mp3'), song('b.mp3'), song('c.mp3')];

  test(
    'playing a list makes it the queue and starts the chosen track',
    () async {
      final h = Harness();
      await h.controller.playTracks(tracks, start: 1);
      await settle();
      expect(h.current, 'b.mp3');
      expect(h.controller.playing, isTrue);
      expect(h.controller.current.value.reference, tracks[1].reference);
      expect(h.controller.queue.length, 3);
    },
  );

  test('only one player exists and the previous one is released', () async {
    final h = Harness();
    await h.controller.playTracks(tracks);
    await settle();
    await h.controller.next();
    await settle();
    expect(h.players.first.disposed, isTrue);
    expect(h.released, ['a.mp3']);
    expect(h.players.where((player) => !player.disposed), hasLength(1));
    expect(h.current, 'b.mp3');
  });

  test(
    'a finished track advances, and the queue ends without repeat',
    () async {
      final h = Harness();
      await h.controller.playTracks(tracks, start: 1);
      await settle();
      h.player.finish();
      await settle();
      expect(h.current, 'c.mp3');
      h.player.finish();
      await settle();
      expect(h.current, 'c.mp3', reason: 'nothing follows the last track');
      expect(h.players, hasLength(2));
    },
  );

  test('repeat one replays and repeat all wraps', () async {
    final h = Harness();
    await h.controller.playTracks(tracks, start: 2);
    await settle();
    h.controller.setRepeat(QueueRepeat.one);
    h.player.finish();
    await settle();
    expect(h.current, 'c.mp3');
    expect(h.players, hasLength(2));
    h.controller.setRepeat(QueueRepeat.all);
    h.player.finish();
    await settle();
    expect(h.current, 'a.mp3');
  });

  test('previous restarts after three seconds, otherwise goes back', () async {
    final h = Harness();
    await h.controller.playTracks(tracks, start: 1);
    await settle();
    h.player.advance(const Duration(seconds: 5));
    await h.controller.previous();
    expect(h.player.seeks.last, Duration.zero);
    expect(h.current, 'b.mp3');
    await h.controller.previous();
    await settle();
    expect(h.current, 'a.mp3');
  });

  test('unavailable and damaged tracks are skipped during playback', () async {
    final h = Harness(missing: {'b.mp3'}, damaged: {'c.mp3'});
    await h.controller.playTracks([...tracks, song('d.mp3')], start: 1);
    await settle();
    expect(h.current, 'd.mp3');
    final ids = h.controller.queue.entries.map((entry) => entry.id).toList();
    expect(h.controller.unavailable(ids[1]), isTrue);
    expect(h.controller.unavailable(ids[2]), isTrue);
    expect(h.controller.playing, isTrue);
  });

  test('a queue with nothing playable stops instead of looping', () async {
    final h = Harness(missing: {'a.mp3', 'b.mp3', 'c.mp3'});
    h.controller.setRepeat(QueueRepeat.all);
    await h.controller.playTracks(tracks);
    await settle();
    expect(h.opened.length, lessThanOrEqualTo(3));
    expect(h.controller.message, isNotNull);
    expect(h.controller.playing, isFalse);
  });

  test('removing the current track plays the next one', () async {
    final h = Harness();
    await h.controller.playTracks(tracks);
    await settle();
    await h.controller.removeAt(0);
    await settle();
    expect(h.current, 'b.mp3');
    expect(h.controller.playing, isTrue);
    await h.controller.removeAt(1);
    await h.controller.removeAt(0);
    await settle();
    expect(h.controller.active, isFalse);
    expect(h.players.every((player) => player.disposed), isTrue);
  });

  test('stop clears the queue and releases the file', () async {
    final h = Harness();
    await h.controller.playTracks(tracks);
    await settle();
    await h.controller.stop();
    expect(h.controller.active, isFalse);
    expect(h.player.disposed, isTrue);
    expect(h.released, ['a.mp3']);
  });

  test('a handed-over selection is used once and not released', () async {
    final h = Harness();
    var releasedByScreen = false;
    final selection = SelectedFile(
      details: const FileDetails(name: 'picked.mp3'),
      access: TestFileAccess(Uint8ListEmpty.value),
      reference: Uri.parse('content://provider/picked'),
      releaseSelection: () async => releasedByScreen = true,
    );
    await h.controller.playSelection(selection);
    await settle();
    expect(h.current, 'picked.mp3');
    expect(h.opened, isEmpty, reason: 'the selection is used directly');
    await h.controller.stop();
    expect(releasedByScreen, isFalse, reason: 'the opening screen owns it');
  });

  // A file from Haven or from another app cannot be opened again by its
  // reference, so playing it again has to use the selection it came with.
  for (final private in [true, false]) {
    final from = private ? 'Haven' : 'Open with';
    SelectedFile handed() => SelectedFile(
      details: const FileDetails(name: 'picked.mp3'),
      access: TestFileAccess(Uint8ListEmpty.value),
      private: private,
    );

    test('$from: a handed-over file plays again with repeat one', () async {
      final h = Harness(missing: {'picked.mp3'});
      await h.controller.playSelection(handed());
      await settle();
      h.controller.setRepeat(QueueRepeat.one);
      h.player.finish();
      await settle();
      expect(h.controller.message, isNull);
      expect(h.players, hasLength(2));
      expect(h.controller.playing, isTrue);
    });

    test('$from: a handed-over file that failed can be retried', () async {
      final h = Harness(missing: {'picked.mp3'});
      await h.controller.playSelection(handed());
      await settle();
      h.player.status = PlaybackStatus.failed;
      await h.controller.play();
      await settle();
      expect(h.controller.message, isNull);
      expect(h.players, hasLength(2));
      expect(h.controller.playing, isTrue);
    });
  }

  test('a handed-over file is there again after the next song', () async {
    final h = Harness(missing: {'picked.mp3'});
    var releasedByUs = false;
    await h.controller.playTracks(tracks);
    await settle();
    await h.controller.playSelection(
      SelectedFile(
        details: const FileDetails(name: 'picked.mp3'),
        access: TestFileAccess(Uint8ListEmpty.value),
        reference: Uri.parse('content://provider/picked'),
        releaseSelection: () async => releasedByUs = true,
      ),
    );
    await settle();
    await h.controller.next();
    await settle();
    await h.controller.jumpTo(1);
    await settle();
    expect(h.current, 'picked.mp3');
    expect(h.controller.playing, isTrue);
    await h.controller.stop();
    expect(releasedByUs, isFalse, reason: 'the opening screen owns it');
  });

  test('reopening is tried first, and Stop forgets the selection', () async {
    final missing = <String>{};
    final h = Harness(missing: missing);
    final reference = Uri.parse('content://provider/picked');
    await h.controller.playSelection(
      SelectedFile(
        details: const FileDetails(name: 'picked.mp3'),
        access: TestFileAccess(Uint8ListEmpty.value),
        reference: reference,
      ),
    );
    await settle();
    h.controller.setRepeat(QueueRepeat.one);
    h.player.finish();
    await settle();
    // It could be reopened, so the fresh one is used and later released.
    expect(h.opened, ['picked.mp3']);
    await h.controller.stop();
    expect(h.released, ['picked.mp3']);

    missing.add('picked.mp3');
    await h.controller.playTracks([
      AudioTrack(
        reference: reference,
        details: const FileDetails(name: 'picked.mp3'),
      ),
    ]);
    await settle();
    expect(h.controller.message, 'This file is no longer available.');
  });

  test('opening one sound keeps the queue around it', () async {
    final h = Harness();
    await h.controller.playTracks(tracks, start: 1);
    await settle();
    final before = [for (final e in h.controller.queue.entries) e.track];
    await h.controller.playSelection(
      SelectedFile(
        details: const FileDetails(name: 'beep.wav'),
        access: TestFileAccess(Uint8ListEmpty.value),
        reference: Uri.parse('content://provider/beep'),
      ),
    );
    await settle();
    expect(h.current, 'beep.wav');
    expect(h.controller.playing, isTrue);
    expect(h.controller.queue.length, before.length + 1);
    expect(h.controller.queue.index, 2);
    await h.controller.next();
    await settle();
    expect(h.current, before[2].filename);
  });

  test('listening rules: history after 10 s, a play after half', () async {
    final h = Harness(duration: const Duration(seconds: 60));
    await h.controller.playTracks(tracks);
    await settle();
    // Near the end the next track is prepared, so keep hold of this one.
    final playing = h.player;
    for (var i = 0; i < 9; i++) {
      playing.advance(const Duration(seconds: 1));
    }
    await settle();
    expect(h.store.history, isEmpty);
    playing.advance(const Duration(seconds: 1));
    playing.advance(const Duration(seconds: 1));
    await settle();
    expect(h.store.history.single.file.reference, tracks[0].reference);
    // A seek is a jump and does not count as listening.
    await h.controller.seek(const Duration(seconds: 55));
    playing.advance(const Duration(seconds: 1));
    expect(h.store.entry(tracks[0].reference)?.plays ?? 0, 0);
    for (var i = 0; i < 20; i++) {
      playing.advance(const Duration(seconds: 1));
    }
    expect(h.store.entry(tracks[0].reference)!.plays, 1);
  });

  test('history and play counts each stay off when disabled', () async {
    // Since Milestone 16 these are separate switches.
    final h = Harness(duration: const Duration(seconds: 20));
    await h.store.setRememberHistory(false);
    await h.store.setCountStatistics(false);
    await h.controller.playTracks(tracks);
    await settle();
    for (var i = 0; i < 15; i++) {
      h.player.advance(const Duration(seconds: 1));
    }
    h.player.finish();
    await settle();
    expect(h.store.history, isEmpty);
    expect(h.store.entry(tracks[0].reference)?.plays ?? 0, 0);
  });

  test('long recordings resume from their saved position', () async {
    final h = Harness(duration: const Duration(minutes: 40));
    await h.store.savePosition(
      tracks[0].reference,
      const Duration(minutes: 12),
    );
    await h.controller.playTracks(tracks);
    await settle();
    expect(h.player.seeks, [const Duration(minutes: 12)]);
    expect(h.controller.playing, isTrue);
  });

  test('short tracks never resume mid-way', () async {
    final h = Harness(duration: const Duration(minutes: 3));
    await h.store.savePosition(tracks[0].reference, const Duration(minutes: 1));
    await h.controller.playTracks(tracks);
    await settle();
    expect(h.player.seeks, isEmpty);
  });

  test('speed carries over to the next track', () async {
    final h = Harness();
    await h.controller.playTracks(tracks);
    await settle();
    await h.controller.setRate(1.5);
    await h.controller.next();
    await settle();
    expect(h.player.state.rate, 1.5);
    await h.controller.setRate(10);
    expect(h.controller.rate, maxPlaybackSpeed);
  });

  test('sleep timer pauses after its duration', () async {
    final h = Harness();
    await h.controller.playTracks(tracks);
    await settle();
    h.controller.setSleepTimer(const Duration(milliseconds: 80));
    expect(h.controller.sleepTimerActive, isTrue);
    expect(h.controller.sleepAt, isNotNull);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(h.controller.playing, isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 120));
    await settle();
    expect(h.controller.playing, isFalse);
    expect(h.controller.sleepTimerActive, isFalse);
  });

  test('cancelling the sleep timer keeps playback going', () async {
    final h = Harness();
    await h.controller.playTracks(tracks);
    await settle();
    h.controller.setSleepTimer(const Duration(milliseconds: 40));
    h.controller.cancelSleepTimer();
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(h.controller.playing, isTrue);
  });

  test('sleep at the end of the track stops advancing', () async {
    final h = Harness();
    await h.controller.playTracks(tracks);
    await settle();
    h.controller.sleepAfterCurrentTrack();
    h.player.finish();
    await settle();
    expect(h.current, 'a.mp3');
    expect(h.players, hasLength(1));
    expect(h.controller.sleepTimerActive, isFalse);
  });

  test('stop after a chosen queue entry plays on until it finishes', () async {
    final h = Harness();
    await h.controller.playTracks(tracks);
    await settle();
    final second = h.controller.queue.entries[1];
    h.controller.stopAfterEntry(second.id);
    expect(h.controller.stopAfterEntryId, second.id);

    // The current track ends: playback goes on to the marked one.
    h.player.finish();
    await settle();
    expect(h.current, 'b.mp3');
    expect(h.controller.stopAfterEntryId, second.id);

    // The marked one ends: playback stops there and the mark is gone.
    h.players.last.finish();
    await settle();
    expect(h.current, 'b.mp3');
    expect(h.controller.stopAfterEntryId, isNull);
  });

  test('choosing the marked entry again clears the mark, and the sleep '
      'timer off clears it too', () async {
    final h = Harness();
    await h.controller.playTracks(tracks);
    await settle();
    final second = h.controller.queue.entries[1];
    h.controller.stopAfterEntry(second.id);
    h.controller.stopAfterEntry(second.id);
    expect(h.controller.stopAfterEntryId, isNull);
    h.controller.stopAfterEntry(second.id);
    h.controller.cancelSleepTimer();
    expect(h.controller.stopAfterEntryId, isNull);
  });

  test(
    'A-B repeat sets points on the engine and a new track starts clean',
    () async {
      final h = Harness();
      await h.controller.playTracks(tracks);
      await settle();
      h.player.advance(const Duration(seconds: 20));
      await h.controller.setLoopA();
      expect(h.controller.loopA, const Duration(seconds: 20));
      expect(h.controller.looping, isFalse);
      expect(h.player.properties['ab-loop-a'], '20.000');
      expect(h.player.properties['ab-loop-b'], 'no');

      // The end must come after the start.
      expect(await h.controller.setLoopB(), isFalse);
      expect(h.controller.loopB, isNull);
      h.player.advance(const Duration(seconds: 15));
      expect(await h.controller.setLoopB(), isTrue);
      expect(h.controller.looping, isTrue);
      expect(h.player.properties['ab-loop-b'], '35.000');
      expect(
        h.player.seeks.last,
        const Duration(seconds: 20),
        reason: 'setting the end starts the repeat from the start',
      );

      // Moving the start past the end drops the end.
      h.player.advance(const Duration(seconds: 30));
      await h.controller.setLoopA();
      expect(h.controller.loopB, isNull);
      expect(h.controller.looping, isFalse);

      await h.controller.clearLoop();
      expect(h.controller.loopA, isNull);
      expect(h.player.properties['ab-loop-a'], 'no');

      await h.controller.setLoopA();
      await h.controller.next();
      await settle();
      expect(
        h.controller.loopA,
        isNull,
        reason: 'the next track is not looped',
      );
    },
  );

  test('playNext and addToQueue extend without interrupting', () async {
    final h = Harness();
    await h.controller.playTracks([tracks[0]]);
    await settle();
    await h.controller.addToQueue([tracks[2]]);
    await h.controller.playNext([tracks[1]]);
    expect(h.players, hasLength(1));
    expect(h.controller.queue.entries.map((entry) => entry.track.filename), [
      'a.mp3',
      'b.mp3',
      'c.mp3',
    ]);
  });

  test(
    'stop and removing the last playing track release audio focus',
    () async {
      final coordinator = SpyMediaCoordinator();
      final h = Harness(coordinator: coordinator);
      await h.controller.playTracks([tracks[0], tracks[1]], start: 1);
      await settle();
      expect(coordinator.activeKind, MediaKind.audio);

      await h.controller.removeAt(1);
      expect(coordinator.released, MediaKind.audio);
      expect(coordinator.activeKind, isNull);

      coordinator.released = null;
      await h.controller.playTracks([tracks[0]]);
      await settle();
      await h.controller.stop();
      expect(coordinator.released, MediaKind.audio);
      expect(coordinator.activeKind, isNull);
    },
  );

  test(
    'dispose releases the opened file and unregisters the session',
    () async {
      final coordinator = SpyMediaCoordinator();
      final h = Harness(coordinator: coordinator);
      await h.controller.playTracks([tracks[0]]);
      await settle();
      expect(h.released, isEmpty);
      h.controller.dispose();
      await settle();
      expect(h.player.disposed, isTrue);
      expect(h.released, ['a.mp3']);
      expect(coordinator.unregistered, MediaKind.audio);
    },
  );

  group('AudioStore persistence', () {
    late Directory directory;

    setUp(() async {
      directory = await Directory.systemTemp.createTemp('porta-audio-store-');
    });

    tearDown(() async {
      // Windows refuses to delete a folder while another process, such as
      // an indexer, briefly holds a file in it. Retry before giving up.
      for (var attempt = 0; ; attempt++) {
        try {
          await directory.delete(recursive: true);
          return;
        } on FileSystemException {
          if (attempt == 10) rethrow;
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
      }
    });

    AudioStore open() => AudioStore(
      data: JsonFile(
        () async => File('${directory.path}/audio.json'),
        maxBytes: 1 << 20,
      ),
      catalog: JsonFile(
        () async => File('${directory.path}/catalog.json'),
        maxBytes: 1 << 20,
      ),
    );

    test(
      'playlists, history, positions and settings survive a restart',
      () async {
        final store = open();
        await store.load();
        final files = [for (final track in tracks) track.libraryFile];
        final id = await store.createPlaylist('Road trip', files: files);
        await store.movePlaylistEntry(id, 0, 2);
        await store.removeFromPlaylist(id, 0);
        await store.describePlaylist(id, 'Long drives');
        await store.recordHistory(files[0]);
        await store.savePosition(
          files[1].reference,
          const Duration(minutes: 30),
        );
        await store.addBookmark(
          files[1].reference,
          const Bookmark(Duration(minutes: 2)),
        );
        await store.setSkipIntervals(back: 15, forward: 60);
        await store.setVolumeBoost(150);
        store.markSeen([files[0].reference]);
        final seen = store.entry(files[0].reference)!.seen;
        store.countPlay(files[0].reference);
        await store.flush();

        final reopened = open();
        await reopened.load();
        final playlist = reopened.playlist(id)!;
        expect(playlist.name, 'Road trip');
        expect(playlist.description, 'Long drives');
        expect(playlist.entries.map((entry) => entry.details.name), [
          'c.mp3',
          'a.mp3',
        ]);
        expect(reopened.history.single.file.reference, files[0].reference);
        expect(
          reopened.position(files[1].reference),
          const Duration(minutes: 30),
        );
        expect(
          reopened.bookmarks(files[1].reference).single.position,
          const Duration(minutes: 2),
        );
        expect(reopened.skipBack, const Duration(seconds: 15));
        expect(reopened.skipForward, const Duration(seconds: 60));
        expect(reopened.volumeBoost, 150);
        expect(reopened.entry(files[0].reference)!.plays, 1);
        // Stored with millisecond precision.
        expect(
          reopened.entry(files[0].reference)!.seen.millisecondsSinceEpoch,
          seen.millisecondsSinceEpoch,
        );
      },
    );

    test(
      'discovery dates survive a library refresh and metadata reset',
      () async {
        final store = open();
        store.markSeen([tracks[0].reference]);
        final first = store.entry(tracks[0].reference)!.seen;
        await Future<void>.delayed(const Duration(milliseconds: 5));
        store.markSeen([tracks[0].reference]);
        store.saveTags(
          tracks[0].reference,
          signature: '1:2',
          tags: const AudioTags(title: 'T'),
        );
        store.clearMetadata();
        expect(store.entry(tracks[0].reference)!.seen, first);
        expect(store.entry(tracks[0].reference)!.tags, isNull);
        await store.flush();
      },
    );

    test('a failed write is reported and rolled back', () async {
      final blocker = File('${directory.path}/blocked');
      await blocker.writeAsString('not a folder');
      final store = AudioStore(
        data: JsonFile(
          () async => File('${blocker.path}/audio.json'),
          maxBytes: 1 << 20,
        ),
      );
      await expectLater(
        store.createPlaylist('Lost'),
        throwsA(isA<AudioStoreFailure>()),
      );
      expect(store.playlists, isEmpty);
      expect(store.storageFailed, isTrue);
    });

    test(
      'a failed write rolls back folders, lyrics offsets and overrides',
      () async {
        var dataPath = '${directory.path}/audio.json';
        final store = AudioStore(
          data: JsonFile(() async => File(dataPath), maxBytes: 1 << 20),
        );
        await store.load();
        await store.addMusicFolder('/music');
        await store.setLyricsOffset(
          tracks[0].reference,
          const Duration(seconds: 2),
        );
        await store.setOverride(
          tracks[0].reference,
          const AudioTags(title: 'Edited'),
        );

        final blocker = File('${directory.path}/blocked');
        await blocker.writeAsString('not a folder');
        dataPath = '${blocker.path}/audio.json';

        await expectLater(
          store.addMusicFolder('/other'),
          throwsA(isA<AudioStoreFailure>()),
        );
        expect(store.musicFolders, ['/music']);

        await expectLater(
          store.setLyricsOffset(
            tracks[1].reference,
            const Duration(seconds: 5),
          ),
          throwsA(isA<AudioStoreFailure>()),
        );
        expect(
          store.lyricsOffset(tracks[0].reference),
          const Duration(seconds: 2),
        );
        expect(store.lyricsOffset(tracks[1].reference), Duration.zero);

        await expectLater(
          store.setOverride(
            tracks[1].reference,
            const AudioTags(title: 'Second edit'),
          ),
          throwsA(isA<AudioStoreFailure>()),
        );
        expect(store.trackOverride(tracks[0].reference)?.title, 'Edited');
        expect(store.trackOverride(tracks[1].reference), isNull);
      },
    );

    test(
      'music-folder exclusions persist and are removed with their root',
      () async {
        final store = open();
        await store.load();
        await store.addMusicFolder('/music');
        await store.excludeMusicFolder('/music/Voice notes');

        expect(
          store.isMusicFolderExcluded('/music/Voice notes/memo.m4a'),
          isTrue,
        );
        expect(store.isMusicFolderExcluded('/music archive/song.mp3'), isFalse);

        await store.flush();
        final reopened = open();
        await reopened.load();
        expect(reopened.excludedMusicFolders, ['/music/Voice notes']);

        await reopened.removeMusicFolder('/music');
        expect(reopened.excludedMusicFolders, isEmpty);
      },
    );

    test('a music root cannot exclude itself', () async {
      final store = open();
      await store.load();
      await store.addMusicFolder('/music');

      expect(
        () => store.excludeMusicFolder('/music'),
        throwsA(isA<AudioStoreLimit>()),
      );
    });

    test('a damaged file keeps defaults and reports the failure', () async {
      await File('${directory.path}/audio.json').writeAsString('{broken');
      final store = open();
      await store.load();
      expect(store.storageFailed, isTrue);
      expect(store.playlists, isEmpty);
      expect(store.rememberHistory, isTrue);
    });

    test('playlist names are validated and deleting keeps the files', () async {
      final store = open();
      await expectLater(
        store.createPlaylist('  '),
        throwsA(isA<AudioStoreLimit>()),
      );
      final id = await store.createPlaylist('Mix');
      await expectLater(
        store.createPlaylist('mix'),
        throwsA(isA<AudioStoreLimit>()),
      );
      await store.addToPlaylist(id, [
        LibraryFile(Uri.file('/m/a.mp3'), const FileDetails(name: 'a.mp3')),
      ]);
      await store.deletePlaylist(id);
      expect(store.playlists, isEmpty);
    });
  });
}
