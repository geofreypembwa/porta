import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart'
    show Brightness, ColorScheme, Colors, HSLColor, Icons;
import 'package:porta/features/audio/data/json_file.dart';
import 'package:porta/features/device_library/device_library.dart';
import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/library/local_library.dart';
import 'package:porta/features/media/folder_tree.dart';
import 'package:porta/features/media/media_coordinator.dart';
import 'package:porta/features/media/play_queue.dart';
import 'package:porta/features/video/data/video_library.dart';
import 'package:porta/features/video/data/video_platform.dart';
import 'package:porta/features/video/data/video_store.dart';
import 'package:porta/features/video/domain/subtitle_files.dart';
import 'package:porta/features/video/domain/video_item.dart';
import 'package:porta/features/video/playback/video_playback.dart';
import 'package:porta/features/video/presentation/video_list_view.dart';
import 'package:porta/features/video/presentation/video_player_screen.dart';
import 'package:porta/features/video/presentation/video_tint.dart';

import 'support/fake_video.dart';
import 'support/spy_coordinator.dart';
import 'support/test_file_access.dart';

VideoItem clip(
  String name, {
  String folder = '/videos',
  VideoInfo info = VideoInfo.empty,
}) => VideoItem(
  reference: Uri.file('$folder/$name'),
  details: FileDetails(name: name, byteLength: 100),
  folder: folder,
  info: info,
);

class Harness {
  Harness({
    this.duration = const Duration(minutes: 20),
    Set<String> failing = const {},
    Set<String> broken = const {},
    Map<String, String> properties = const {},
    this.siblings = const [],
    MediaCoordinator? coordinator,
  }) : coordinator = coordinator ?? MediaCoordinator() {
    playback = VideoPlayback(
      store: store,
      platform: VideoPlatform(android: false),
      open: (item) async => SelectedFile(
        details: item.details,
        access: TestFileAccess(Uint8List(0)),
        reference: item.reference,
        releaseSelection: () async => released.add(item.details.name),
      ),
      createSession: (file, decoder) {
        final session = FakeVideoSession(
          file,
          decoder,
          duration: duration,
          // [failing] files decode only in software; [broken] never decode.
          failToDecode:
              broken.contains(file.details.name) ||
              decoder != DecoderMode.software &&
                  failing.contains(file.details.name),
          properties: {...properties},
        );
        sessions.add(session);
        return session;
      },
      coordinator: this.coordinator,
      listSiblings: (_) async => siblings,
    );
  }

  final Duration duration;
  final List<(String, String)> siblings;
  final MediaCoordinator coordinator;
  final store = VideoStore();
  late final VideoPlayback playback;
  final sessions = <FakeVideoSession>[];
  final released = <String>[];

  FakeVideoSession get session => sessions.last;
  String? get current => playback.item?.filename;
}

Future<void> settle() async {
  for (var i = 0; i < 8; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  group('Video domain', () {
    test('metadata maps only reported values and handles rotation', () {
      final info = VideoInfo.fromMap({
        'durationMs': 90500,
        'width': 1920,
        'height': 1080,
        'rotation': 90,
        'frameCount': 2715,
        'colorTransfer': 6,
        'title': '  ',
        'bitrate': 0,
      });
      expect(info.duration, const Duration(milliseconds: 90500));
      expect(info.displayWidth, 1080);
      expect(info.displayHeight, 1920);
      expect(info.title, isNull, reason: 'a blank title is not a title');
      expect(info.bitrate, isNull, reason: 'zero is not a reported bitrate');
      expect(info.hdrMetadata, isTrue);
      expect(info.averageFrameRate, closeTo(30, 0.01));
      expect(VideoInfo.decode(info.toJson())!.rotation, 90);
      expect(VideoInfo.fromMap({'rotation': 45}).rotation, isNull);
    });

    test('titles and resolution labels never come from the filename', () {
      final item = clip('Holiday 4K HDR.mp4');
      expect(item.title, 'Holiday 4K HDR');
      expect(item.resolutionLabel, isNull);
      expect(item.portrait, isNull);
      final portrait = clip(
        'Phone.mp4',
        info: const VideoInfo(width: 1080, height: 1920),
      );
      expect(portrait.resolutionLabel, '1080p');
      expect(portrait.portrait, isTrue);
      expect(resolutionName(3840, 2160), '4K');
      expect(resolutionName(1280, 720), '720p');
      expect(resolutionName(640, 360), 'SD');
      expect(portrait.copyWith(customTitle: 'Mine').title, 'Mine');
    });

    test('subtitle files match by name and language only', () {
      final matches = matchSubtitles('Movie.mkv', [
        'Movie.srt',
        'movie.en.srt',
        'Movie.sw.forced.vtt',
        'Movie 2.srt',
        'Other.srt',
        'Movie.en.sdh.srt',
        'Movie.txt',
      ]);
      expect(matches.map((match) => match.name), [
        'Movie.srt',
        'Movie.en.sdh.srt',
        'Movie.sw.forced.vtt',
        'movie.en.srt',
      ]);
      expect(matches[1].hearingImpaired, isTrue);
      expect(matches[2].language, 'sw');
      expect(matches[2].forced, isTrue);
    });

    test('folder trees keep one root per volume', () {
      final roots = buildMediaFolders<VideoItem>(
        [
          clip('a.mp4', folder: '/storage/emulated/0/Movies'),
          clip('b.mp4', folder: '/storage/emulated/0/DCIM/Camera'),
        ],
        folderOf: (item) => item.folder,
        volumeOf: (_) => 'Internal storage',
        compareItems: (a, b) => a.filename.compareTo(b.filename),
      );
      expect(roots.single.path, '/storage/emulated/0');
      expect(roots.single.folders.map((folder) => folder.name), [
        'DCIM',
        'Movies',
      ]);
      expect(roots.single.totalItems, 2);
      expect(roots.single.find('/storage/emulated/0/DCIM/Camera')!.length, 3);
    });

    test('sorting is stable and puts missing values last', () {
      final store = VideoStore();
      final items = [
        clip('b.mp4', info: const VideoInfo(duration: Duration(minutes: 2))),
        clip('a.mp4'),
        clip('c.mp4', info: const VideoInfo(duration: Duration(minutes: 1))),
      ];
      expect(
        sortVideos(
          items,
          VideoSort.duration,
          store: store,
        ).map((i) => i.filename),
        ['c.mp4', 'b.mp4', 'a.mp4'],
      );
      expect(
        sortVideos(
          items,
          VideoSort.duration,
          descending: true,
          store: store,
        ).map((i) => i.filename),
        ['b.mp4', 'c.mp4', 'a.mp4'],
      );
    });
  });

  group('VideoStore', () {
    late Directory directory;

    setUp(() async {
      directory = await Directory.systemTemp.createTemp('porta-video-store-');
    });

    tearDown(() async {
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

    VideoStore open() => VideoStore(
      data: JsonFile(
        () async => File('${directory.path}/video.json'),
        maxBytes: 1 << 20,
      ),
      catalog: JsonFile(
        () async => File('${directory.path}/catalog.json'),
        maxBytes: 1 << 20,
      ),
    );

    test('settings, sorts, playlists and progress survive a restart', () async {
      final store = open();
      await store.load();
      final a = clip('a.mp4');
      await store.updateSettings({
        'resume': 'automatic',
        'seekBack': 15,
        'decoder': 'software',
      });
      await store.setSort('all', 'duration', true);
      await store.setGrid('all', true);
      final id = await store.createPlaylist(
        'Lectures',
        files: [a.libraryFile, a.libraryFile],
      );
      await store.savePosition(
        a.reference,
        const Duration(minutes: 5),
        const Duration(minutes: 40),
      );
      await store.addBookmark(
        a.reference,
        const VideoBookmark(Duration(minutes: 3), name: 'Intro'),
      );
      store.markSeen([a.reference]);
      store.countView(a.reference);
      store.setDelays(
        a.reference,
        subtitle: const Duration(milliseconds: -300),
      );
      await store.flush();

      final reopened = open();
      await reopened.load();
      expect(reopened.settings.resume, ResumeMode.automatic);
      expect(reopened.settings.seekBack, 15);
      expect(reopened.settings.decoder, DecoderMode.software);
      expect(reopened.sortFor('all'), ('duration', true));
      expect(reopened.gridFor('all'), isTrue);
      expect(
        reopened.playlist(id)!.entries,
        hasLength(2),
        reason: 'duplicates are allowed',
      );
      expect(
        reopened.position(a.reference)!.position,
        const Duration(minutes: 5),
      );
      expect(reopened.bookmarks(a.reference).single.name, 'Intro');
      expect(reopened.record(a.reference)!.views, 1);
      expect(
        reopened.record(a.reference)!.subtitleDelay,
        const Duration(milliseconds: -300),
      );
    });

    test('positions near the start or end are not kept', () async {
      final store = VideoStore();
      final ref = clip('a.mp4').reference;
      await store.savePosition(
        ref,
        const Duration(seconds: 5),
        const Duration(minutes: 10),
      );
      expect(store.position(ref), isNull);
      await store.savePosition(
        ref,
        const Duration(minutes: 2),
        const Duration(minutes: 10),
      );
      expect(store.watchState(ref), WatchState.inProgress);
      await store.savePosition(
        ref,
        const Duration(minutes: 9, seconds: 55),
        const Duration(minutes: 10),
      );
      expect(store.position(ref), isNull);
      await store.setWatched([ref], true);
      expect(store.watchState(ref), WatchState.watched);
      expect(
        store.record(ref)!.views,
        0,
        reason: 'marking never counts a view',
      );
    });

    test('a failed write rolls back', () async {
      final blocker = File('${directory.path}/blocked');
      await blocker.writeAsString('not a folder');
      final store = VideoStore(
        data: JsonFile(
          () async => File('${blocker.path}/video.json'),
          maxBytes: 1 << 20,
        ),
      );
      await expectLater(
        store.createPlaylist('Lost'),
        throwsA(isA<VideoStoreFailure>()),
      );
      expect(store.playlists, isEmpty);
    });

    test('invalid settings fall back to safe defaults', () {
      final settings = VideoSettings.decode({
        'seekBack': 9999,
        'speed': 99,
        'decoder': 'turbo',
        'controlsTimeout': -4,
      });
      expect(settings.seekBack, 120);
      expect(settings.defaultSpeed, 8);
      expect(settings.decoder, DecoderMode.automatic);
      expect(settings.controlsTimeout, 0);
    });
  });

  group('VideoPlayback', () {
    final items = [clip('one.mp4'), clip('two.mp4'), clip('three.mp4')];

    test('a single video stops at the end unless autoplay is on', () async {
      final h = Harness();
      await h.playback.playItems(items, start: 0);
      await settle();
      expect(h.playback.playing, isTrue);
      h.session.finish();
      await settle();
      expect(h.current, 'one.mp4');
      expect(h.sessions, hasLength(1));
      expect(h.store.watchState(items[0].reference), WatchState.watched);
    });

    test('playlists continue and repeat follows the queue', () async {
      final h = Harness();
      await h.playback.playItems(items, start: 2, continuous: true);
      await settle();
      h.session.finish();
      await settle();
      expect(h.current, 'three.mp4', reason: 'nothing follows without repeat');
      // Replay the last video with repeat all on; its end now wraps.
      h.playback.setRepeat(QueueRepeat.all);
      await h.playback.play();
      h.session.finish();
      await settle();
      expect(h.current, 'one.mp4');
    });

    test('resume asks by default and waits for the viewer', () async {
      final h = Harness();
      await h.store.savePosition(
        items[0].reference,
        const Duration(minutes: 7),
        const Duration(minutes: 20),
      );
      await h.playback.playItems(items, start: 0);
      await settle();
      expect(h.playback.pendingResume, const Duration(minutes: 7));
      expect(h.playback.playing, isFalse);
      await h.playback.resumeSaved();
      expect(h.session.seeks.last, const Duration(minutes: 7));
      expect(h.playback.playing, isTrue);
    });

    test('automatic resume seeks and start over clears the position', () async {
      final h = Harness();
      await h.store.updateSettings({'resume': 'automatic'});
      await h.store.savePosition(
        items[0].reference,
        const Duration(minutes: 3),
        const Duration(minutes: 20),
      );
      await h.playback.playItems(items, start: 0);
      await settle();
      expect(h.session.seeks, [const Duration(minutes: 3)]);
      await h.playback.startOver();
      expect(h.store.position(items[0].reference), isNull);
    });

    test('a position beyond a replaced file’s length is ignored', () async {
      final h = Harness(duration: const Duration(minutes: 2));
      await h.store.updateSettings({'resume': 'automatic'});
      await h.store.savePosition(
        items[0].reference,
        const Duration(minutes: 9),
        const Duration(minutes: 20),
      );
      await h.playback.playItems(items, start: 0);
      await settle();
      expect(h.session.seeks, isEmpty);
      expect(h.playback.playing, isTrue);
    });

    test('switching videos saves each position under its own video', () async {
      final h = Harness();
      final first = items[0];
      final second = items[1];
      await h.playback.playItems([first, second], start: 0);
      await settle();
      await h.playback.seek(const Duration(minutes: 5));
      await settle();
      await h.playback.playItems([first, second], start: 1);
      await settle();
      expect(h.current, 'two.mp4');
      expect(
        h.store.position(first.reference)?.position,
        const Duration(minutes: 5),
        reason: 'the previous video keeps its own position',
      );
      expect(
        h.store.position(second.reference),
        isNull,
        reason: 'the next video must not inherit the previous position',
      );
    });

    test('replaying a finished video reapplies playback settings', () async {
      final h = Harness();
      await h.playback.playItems(items, start: 0);
      await settle();
      await h.playback.setSubtitleDelay(const Duration(milliseconds: -300));
      h.session.properties.remove('sub-delay');
      h.session.finish();
      await settle();
      expect(h.playback.ended, isTrue);
      await h.playback.play();
      await settle();
      await settle();
      expect(h.session.properties['sub-delay'], '-0.300');
      expect(h.playback.playing, isTrue);
    });

    test('a view counts after 30 seconds of watching, not seeking', () async {
      final h = Harness();
      await h.playback.playItems(items, start: 0);
      await settle();
      await h.playback.seek(const Duration(minutes: 15));
      h.session.advance(const Duration(seconds: 1));
      expect(h.store.record(items[0].reference)?.views ?? 0, 0);
      for (var i = 0; i < 31; i++) {
        h.session.advance(const Duration(seconds: 1));
      }
      expect(h.store.record(items[0].reference)!.views, 1);
      expect(h.store.history.single.file.reference, items[0].reference);
      for (var i = 0; i < 60; i++) {
        h.session.advance(const Duration(seconds: 1));
      }
      expect(
        h.store.record(items[0].reference)!.views,
        1,
        reason: 'one view per viewing',
      );
    });

    test('short clips count after half their length', () async {
      final h = Harness(duration: const Duration(seconds: 20));
      await h.playback.playItems(items, start: 0);
      await settle();
      for (var i = 0; i < 11; i++) {
        h.session.advance(const Duration(seconds: 1));
      }
      expect(h.store.record(items[0].reference)!.views, 1);
    });

    test(
      'hardware failure retries once in software at the same position',
      () async {
        final h = Harness(failing: {'one.mp4'});
        await h.playback.playItems(items, start: 0);
        await settle();
        expect(h.sessions, hasLength(2));
        expect(h.sessions.first.disposed, isTrue);
        expect(h.session.decoder, DecoderMode.software);
        expect(h.playback.message, contains('software decoding'));
        expect(h.playback.playing, isTrue);
      },
    );

    test('a software failure is reported without retrying forever', () async {
      final h = Harness(broken: {'one.mp4'});
      await h.playback.playItems(items, start: 0);
      await settle();
      expect(h.sessions, hasLength(2), reason: 'one software retry only');
      expect(h.playback.message, isNotNull);
      expect(h.playback.unavailable(h.playback.queue.current!.id), isTrue);
    });

    test('a matching subtitle file loads automatically', () async {
      final h = Harness(
        siblings: [
          ('one.en.srt', '/videos/one.en.srt'),
          ('other.srt', '/videos/other.srt'),
        ],
      );
      await h.playback.playItems(items, start: 0);
      await settle();
      expect(h.session.subtitles, ['one.en.srt']);
      expect(h.playback.subtitleSource, 'one.en.srt');
    });

    test('delays reach the engine and are remembered per video', () async {
      final h = Harness();
      await h.playback.playItems(items, start: 0);
      await settle();
      await h.playback.setSubtitleDelay(const Duration(milliseconds: 500));
      await h.playback.setAudioDelay(const Duration(milliseconds: -200));
      expect(h.session.properties['sub-delay'], '0.500');
      expect(h.session.properties['audio-delay'], '-0.200');
      await h.playback.next();
      await settle();
      await h.playback.previous();
      await settle();
      expect(h.session.properties['sub-delay'], '0.500');
      expect(h.playback.audioDelay, const Duration(milliseconds: -200));
    });

    test('A–B repeat validates its points and uses the engine loop', () async {
      final h = Harness();
      await h.playback.playItems(items, start: 0);
      await settle();
      await h.playback.seek(const Duration(seconds: 30));
      expect(await h.playback.setLoopB(), isFalse, reason: 'A comes first');
      await h.playback.setLoopA();
      await h.playback.seek(const Duration(seconds: 10));
      expect(await h.playback.setLoopB(), isFalse, reason: 'B must follow A');
      await h.playback.seek(const Duration(seconds: 45));
      expect(await h.playback.setLoopB(), isTrue);
      expect(h.session.properties['ab-loop-a'], '30.000');
      expect(h.session.properties['ab-loop-b'], '45.000');
      await h.playback.clearLoop();
      expect(h.session.properties['ab-loop-a'], 'no');
    });

    test('chapters come from the engine and navigate', () async {
      final h = Harness(
        properties: {
          'chapter-list/count': '2',
          'chapter-list/0/time': '0.0',
          'chapter-list/0/title': 'Opening',
          'chapter-list/1/time': '120.5',
        },
      );
      await h.playback.playItems(items, start: 0);
      await settle();
      expect(h.playback.chapters.map((chapter) => chapter.title), [
        'Opening',
        'Chapter 2',
      ]);
      await h.playback.nextChapter();
      expect(h.session.seeks.last, const Duration(milliseconds: 120500));
    });

    test('frame steps are engine commands', () async {
      final h = Harness();
      await h.playback.playItems(items, start: 0);
      await settle();
      await h.playback.stepFrame();
      await h.playback.stepFrame(back: true);
      expect(h.session.commands, [
        ['frame-step'],
        ['frame-back-step'],
      ]);
    });

    test('backgrounding pauses after a short grace period', () async {
      final h = Harness();
      await h.playback.playItems(items, start: 0);
      await settle();
      h.playback.handleLifecycle(AppLifecycleState.paused);
      expect(h.playback.playing, isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 700));
      expect(h.playback.playing, isFalse);
      expect(
        h.store.position(items[0].reference),
        isNull,
        reason: 'too early to keep',
      );
    });

    test('returning quickly cancels the background pause', () async {
      final h = Harness();
      await h.playback.playItems(items, start: 0);
      await settle();
      h.playback.handleLifecycle(AppLifecycleState.paused);
      h.playback.handleLifecycle(AppLifecycleState.resumed);
      await Future<void>.delayed(const Duration(milliseconds: 700));
      expect(h.playback.playing, isTrue);
    });

    test('sleep at the end of the video stops the queue', () async {
      final h = Harness();
      await h.playback.playItems(items, start: 0, continuous: true);
      await settle();
      h.playback.sleepAfterCurrentVideo();
      h.session.finish();
      await settle();
      expect(h.current, 'one.mp4');
      expect(h.sessions, hasLength(1));
    });

    test('stop releases everything', () async {
      final h = Harness();
      await h.playback.playItems(items, start: 0);
      await settle();
      await h.playback.stop();
      expect(h.playback.active, isFalse);
      expect(h.session.disposed, isTrue);
    });
  });

  test('the new gesture choices are kept and bounded', () {
    final changed = const VideoSettings().merge({
      'doubleTapNext': true,
      'gestureSensitivity': 9,
      'swapGestureSides': true,
    });
    expect(changed.doubleTapNext, isTrue);
    expect(changed.swapGestureSides, isTrue);
    expect(changed.gestureSensitivity, 1, reason: 'out of range');
  });

  test('a second subtitle is loaded beside the first', () async {
    final h = Harness();
    addTearDown(h.playback.dispose);
    await h.playback.playItems([clip('a.mp4')]);
    await settle();
    await h.playback.loadSecondSubtitle(memorySelection('a.sw.srt', const []));
    expect(h.session.secondSubtitles, ['a.sw.srt']);
    expect(h.session.subtitles, isEmpty);
    expect(h.playback.secondSubtitle, 'a.sw.srt');
    await h.playback.selectSecondSubtitle(null);
    expect(h.playback.secondSubtitle, isNull);
    expect(h.session.properties['secondary-sid'], 'no');
  });

  test(
    'the equalizer reaches the engine, now and for the next video',
    () async {
      final h = Harness();
      addTearDown(h.playback.dispose);
      await h.playback.playItems([clip('a.mp4')]);
      await settle();
      expect(h.session.properties.containsKey('af'), isFalse);
      await h.playback.setSound({'soundNight': true});
      expect(h.session.properties['af'], contains('acompressor'));
      await h.playback.playItems([clip('b.mp4')]);
      await settle();
      await Future<void>.delayed(const Duration(seconds: 4));
      expect(h.session.properties['af'], contains('acompressor'));
    },
  );

  test('the track the engine picked by itself is known', () async {
    final h = Harness();
    addTearDown(h.playback.dispose);
    await h.playback.playItems([clip('a.mp4')]);
    await settle();
    h.session.properties['sid'] = '1';
    expect(await h.playback.shownSubtitleId(), '1');
  });

  group('skip intro', () {
    Future<Harness> watching(String name, {bool on = true}) async {
      final h = Harness();
      addTearDown(h.playback.dispose);
      await h.store.updateSettings({'skipIntro': on});
      await h.playback.playItems([clip(name)]);
      await settle();
      return h;
    }

    test('is offered inside the marked part of that season only', () async {
      final h = await watching('Show S01E01.mp4');
      final season = h.playback.introSeason!;
      await h.store.markIntro(season, start: const Duration(seconds: 10));
      expect(h.playback.introEnd, isNull, reason: 'no end yet');
      await h.store.markIntro(season, end: const Duration(seconds: 40));
      Future<Duration?> at(int seconds) async {
        await h.playback.seek(Duration(seconds: seconds));
        return h.playback.introEnd;
      }

      expect(await at(5), isNull);
      expect(await at(20), const Duration(seconds: 40));
      expect(await at(40), isNull);
      // Another season has its own.
      expect((await watching('Show S02E01.mp4')).playback.introEnd, isNull);
      expect(h.store.intro('show|2'), isNull);
    });

    test('needs the setting and an episode', () async {
      expect(
        (await watching('Show S01E01.mp4', on: false)).playback.introSeason,
        isNull,
      );
      expect((await watching('holiday.mp4')).playback.introSeason, isNull);
    });

    test('a start after the end drops the end', () async {
      final store = VideoStore();
      await store.markIntro('s|1', end: const Duration(seconds: 30));
      await store.markIntro('s|1', start: const Duration(seconds: 60));
      expect(store.intro('s|1'), (const Duration(seconds: 60), null));
    });
  });

  group('countdown to the next video', () {
    Future<Harness> ended({
      bool viewer = true,
      bool setting = true,
      void Function(Harness h)? before,
    }) async {
      final h = Harness();
      addTearDown(h.playback.dispose);
      if (!setting) await h.store.updateSettings({'countdown': false});
      if (viewer) h.playback.countdownViewers = 1;
      await h.playback.playItems([
        clip('one.mp4'),
        clip('two.mp4'),
      ], continuous: true);
      await settle();
      before?.call(h);
      h.session.finish();
      await settle();
      return h;
    }

    test('waits in the full player, then plays', () async {
      final h = await ended();
      expect((h.current, h.playback.upNext?.filename), ('one.mp4', 'two.mp4'));
      expect(h.playback.countdown, VideoPlayback.countdownSeconds);
      await h.playback.playUpNext();
      await settle();
      expect((h.current, h.playback.countdown), ('two.mp4', null));
    });

    test('plays by itself when the time is up', () async {
      final h = await ended();
      await Future<void>.delayed(
        const Duration(
          seconds: VideoPlayback.countdownSeconds,
          milliseconds: 300,
        ),
      );
      await settle();
      expect(h.current, 'two.mp4');
    });

    test('is called off by cancel, seeking and leaving', () async {
      for (final stop in <Future<void> Function(Harness)>[
        (h) async => h.playback.cancelCountdown(),
        (h) => h.playback.seek(Duration.zero),
        (h) => h.playback.pause(),
        (h) async => h.playback.handleLifecycle(AppLifecycleState.paused),
      ]) {
        final h = await ended();
        await stop(h);
        expect((h.playback.upNext, h.current), (null, 'one.mp4'));
      }
    });

    test('is skipped when off or nobody is looking', () async {
      expect((await ended(setting: false)).current, 'two.mp4');
      expect((await ended(viewer: false)).current, 'two.mp4');
      final hidden = await ended(
        before: (h) => h.playback.handleLifecycle(AppLifecycleState.hidden),
      );
      expect(hidden.current, 'two.mp4');
    });
  });

  group('Media coordination', () {
    test('video pauses audio and resumes it only when asked', () async {
      final coordinator = MediaCoordinator();
      var audioPlaying = true;
      var resumed = 0;
      coordinator.register(
        MediaKind.audio,
        isPlaying: () => audioPlaying,
        pause: () async => audioPlaying = false,
        resume: () async {
          resumed++;
          audioPlaying = true;
        },
      );
      final h = Harness(coordinator: coordinator);
      await h.playback.playItems([clip('a.mp4')], start: 0);
      await settle();
      expect(audioPlaying, isFalse);
      expect(coordinator.pausedBy(MediaKind.audio, MediaKind.video), isTrue);
      await h.playback.stop();
      expect(resumed, 0, reason: 'never resume unexpectedly by default');

      audioPlaying = true;
      coordinator.resumeAudioAfterVideo = true;
      await h.playback.playItems([clip('a.mp4')], start: 0);
      await settle();
      await h.playback.stop();
      expect(resumed, 1);
      expect(audioPlaying, isTrue);
    });

    test('audio pauses video and keeps its position', () async {
      final coordinator = MediaCoordinator();
      final h = Harness(coordinator: coordinator);
      await h.playback.playItems([clip('a.mp4')], start: 0);
      await settle();
      for (var i = 0; i < 40; i++) {
        h.session.advance(const Duration(seconds: 1));
      }
      await coordinator.claim(MediaKind.audio);
      expect(h.playback.playing, isFalse);
      expect(
        h.store.position(clip('a.mp4').reference)!.position,
        const Duration(seconds: 40),
      );
    });

    test('unregister forgets sessions the removed kind paused', () async {
      final coordinator = MediaCoordinator();
      var audioPlaying = true;
      coordinator.register(
        MediaKind.audio,
        isPlaying: () => audioPlaying,
        pause: () async => audioPlaying = false,
        resume: () async => audioPlaying = true,
      );
      coordinator.register(
        MediaKind.video,
        isPlaying: () => false,
        pause: () async {},
        resume: () async {},
      );
      await coordinator.claim(MediaKind.video);
      expect(coordinator.pausedBy(MediaKind.audio, MediaKind.video), isTrue);
      coordinator.unregister(MediaKind.video);
      expect(coordinator.pausedBy(MediaKind.audio, MediaKind.video), isFalse);
      expect(coordinator.activeKind, isNull);
    });

    test('removing the last playing video releases audio focus', () async {
      final coordinator = MediaCoordinator();
      var audioPlaying = true;
      coordinator.register(
        MediaKind.audio,
        isPlaying: () => audioPlaying,
        pause: () async => audioPlaying = false,
        resume: () async => audioPlaying = true,
      );
      final h = Harness(coordinator: coordinator);
      await h.playback.playItems([clip('a.mp4'), clip('b.mp4')], start: 1);
      await settle();
      expect(audioPlaying, isFalse);
      expect(coordinator.activeKind, MediaKind.video);
      await h.playback.removeAt(1);
      expect(coordinator.activeKind, isNull);
    });

    test('dispose releases the opened file and unregisters', () async {
      final coordinator = SpyMediaCoordinator();
      final h = Harness(coordinator: coordinator);
      await h.playback.playItems([clip('a.mp4')], start: 0);
      await settle();
      expect(h.released, isEmpty);
      h.playback.dispose();
      await settle();
      expect(h.session.disposed, isTrue);
      expect(h.released, ['a.mp4']);
      expect(coordinator.unregistered, MediaKind.video);
    });
  });

  group('VideoLibrary', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    late Directory root;
    setUp(() => root = Directory.systemTemp.createTempSync('porta-videos'));
    tearDown(() => root.deleteSync(recursive: true));

    VideoLibrary build(LocalLibrary known, {DeviceLibrary? device}) {
      final library = VideoLibrary(
        store: VideoStore(),
        library: known,
        platform: VideoPlatform(android: false),
        device: device,
        readDesktopInfo: (_) async => null,
      );
      addTearDown(library.dispose);
      return library;
    }

    Set<String> names(VideoLibrary library) => {
      for (final item in library.items) item.filename,
    };

    test('a scan in progress does not empty the list', () async {
      const channel = MethodChannel('test/videos-partial');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final paths = [
        for (final name in ['a.mp4', 'b.mp4', 'c.mp4', 'out/d.mp4'])
          (File('${root.path}/$name')..createSync(recursive: true)).path,
      ];
      var reached = paths;
      var partial = false;
      var broken = false;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method != 'deviceIndexPage') return null;
        if (broken) throw PlatformException(code: 'index_unavailable');
        return {
          'items': [
            for (final path in reached)
              {
                'uri': '${Uri.file(path)}',
                'name': path.split('/').last,
                'bytes': 1,
                'parent': root.path,
                'modified': 1,
              },
          ],
          'partial': partial,
        };
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final device = DeviceLibrary(android: true, channel: channel)
        ..access = DeviceAccess.granted;
      addTearDown(device.dispose);
      final library = build(LocalLibrary(), device: device);
      await library.reload();
      expect(names(library), {'a.mp4', 'b.mp4', 'c.mp4', 'd.mp4'});

      // The scan has only reached a; c was deleted and out/ is now left out.
      File(paths[2]).deleteSync();
      device.excluded = ['${root.path}/out'];
      reached = [paths[0]];
      partial = true;
      await library.reload();
      expect(names(library), {'a.mp4', 'b.mp4'});

      broken = true;
      await library.reload();
      expect(names(library), {
        'a.mp4',
        'b.mp4',
      }, reason: 'the index could not be read');

      // A finished scan has the last word.
      broken = partial = false;
      await library.reload();
      expect(names(library), {'a.mp4'});
    });

    test('a video opened once and deleted since is not listed', () async {
      final here = File('${root.path}/here.mp4')..createSync();
      final known = LocalLibrary();
      for (final (uri, name) in [
        (here.absolute.uri, 'here.mp4'),
        (Uri.file('${root.path}/gone.mp4'), 'gone.mp4'),
        (Uri.parse('content://picker/7'), 'picked.mp4'),
      ]) {
        await known.record(LibraryFile(uri, FileDetails(name: name)));
      }
      final library = build(known);
      await library.reload();
      expect(names(library), {'here.mp4', 'picked.mp4'});
    });
  });

  test('library files map to items with their names', () {
    final file = LibraryFile(
      Uri.parse('content://provider/7'),
      const FileDetails(name: 'clip.webm'),
    );
    final item = VideoItem.fromLibraryFile(file);
    expect(item.title, 'clip');
    expect(item.format, 'WEBM');
    expect(item.libraryFile.reference, file.reference);
  });

  test('skip buttons show the configured seconds where an icon has them', () {
    expect(seekBackIcon(10), Icons.replay_10);
    expect(seekForwardIcon(30), Icons.forward_30);
    expect(seekBackIcon(15), Icons.replay);
    expect(seekForwardIcon(15), Icons.fast_forward_rounded);
  });

  group('thumbnail colours', () {
    Uint8List picture(List<(int, int, int, int)> parts) => Uint8List.fromList([
      for (final (count, r, g, b) in parts)
        for (var i = 0; i < count; i++) ...[r, g, b, 255],
    ]);
    double hue(VideoTint tint) => HSLColor.fromColor(tint.color).hue;

    test('a purple scene reads purple and strongly', () {
      final tint = thumbnailTint(picture([(144, 120, 40, 200)]))!;
      expect(hue(tint), inInclusiveRange(260, 290));
      expect(tint.intensity, greaterThan(0.9));
    });

    test('the strongest colour wins over grey and a little blue', () {
      final tint = thumbnailTint(
        picture([(90, 128, 128, 128), (40, 230, 200, 30), (14, 60, 90, 140)]),
      )!;
      expect(hue(tint), inInclusiveRange(45, 60), reason: 'yellow');
      expect(tint.intensity, lessThan(0.9));
    });

    test('black and white pictures have no colour', () {
      expect(
        thumbnailTint(picture([(100, 20, 20, 20), (44, 220, 220, 220)])),
        isNull,
      );
    });

    test('vivid pictures tint their rows more than muted ones', () {
      final colors = ColorScheme.fromSeed(
        seedColor: Colors.orange,
        brightness: Brightness.dark,
      );
      final base = colors.surfaceContainerLow;
      double distance(VideoTint tint) {
        final c = tintedSurface(tint, colors);
        return (c.r - base.r).abs() +
            (c.g - base.g).abs() +
            (c.b - base.b).abs();
      }

      const purple = Colors.purple;
      expect(
        distance((color: purple, intensity: 1)),
        greaterThan(distance((color: purple, intensity: 0.1))),
      );
    });
  });
}
