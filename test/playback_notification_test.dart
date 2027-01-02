import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:porta/features/audio/audio_services.dart';
import 'package:porta/features/audio/data/audio_store.dart';
import 'package:porta/features/audio/domain/audio_track.dart';
import 'package:porta/features/audio/domain/lyrics.dart';
import 'package:porta/features/audio/playback/audio_controller.dart';
import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/library/local_library.dart';
import 'package:porta/features/media/android_media_session.dart';
import 'package:porta/features/media/interruptions.dart' show inCall;

import 'support/fake_audio.dart';
import 'support/test_file_access.dart';

const _skipBack = 'drawable/porta_skip_back';
const _close = 'drawable/porta_close';
const _heart = 'drawable/porta_favorite';
const _filledHeart = 'drawable/porta_favorite_filled';

AudioTrack _track(String name, {String scheme = 'file'}) => AudioTrack(
  reference: Uri(scheme: scheme, path: '/music/$name'),
  details: FileDetails(name: name),
  tags: const AudioTags(artist: 'Artist'),
);

Future<void> _settle() async {
  for (var i = 0; i < 10; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

class _Rig {
  _Rig({
    Future<Lyrics?> Function(AudioTrack track)? lyrics,
    Future<void> Function()? onNothingToPlay,
    Future<Uint8List?> Function(AudioTrack track)? artwork,
    Future<bool> Function()? onCall,
    int Function()? lyricsRevision,
  }) {
    controller = AudioController(
      store: store,
      open: (track) async => SelectedFile(
        details: track.details,
        access: TestFileAccess(Uint8List(0)),
        reference: track.reference,
      ),
      createPlayer: (file) {
        players.add(FakePlayer(file));
        return players.last;
      },
    );
    session = PortaMediaSession(
      controller,
      artwork: artwork,
      lyrics: lyrics,
      lyricsRevision: lyricsRevision,
      onNothingToPlay: onNothingToPlay,
      onCall: onCall,
    );
    addTearDown(() {
      session.detach();
      controller.dispose();
      store.dispose();
      library.dispose();
    });
  }

  final store = AudioStore();
  final library = LocalLibrary();
  final players = <FakePlayer>[];
  late final AudioController controller;
  late final PortaMediaSession session;

  List<String> get icons => [
    for (final control in session.playbackState.value.controls)
      control.androidIcon,
  ];
  String? get artist => session.mediaItem.value?.artist;

  Future<void> play(List<AudioTrack> tracks) async {
    await controller.playTracks(tracks);
    await _settle();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('buttons', () {
    test(
      'a playing song offers skip back and the heart, a paused one X',
      () async {
        final rig = _Rig()..session.attachLibrary(LocalLibrary());
        await rig.play([_track('a.mp3')]);
        expect(rig.icons, [
          MediaControl.skipToPrevious.androidIcon,
          MediaControl.pause.androidIcon,
          MediaControl.skipToNext.androidIcon,
          _skipBack,
          _heart,
        ]);

        await rig.controller.pause();
        expect(rig.icons, [
          MediaControl.skipToPrevious.androidIcon,
          MediaControl.play.androidIcon,
          MediaControl.skipToNext.androidIcon,
          _skipBack,
          _close,
        ]);
        expect(
          rig.session.playbackState.value.controls.last.action,
          MediaAction.stop,
        );
      },
    );

    testWidgets('during a call no button starts sound, and it says why', (
      tester,
    ) async {
      var call = false;
      final rig = _Rig(onCall: () async => call);
      Future<void> after(Future<void> press) async {
        unawaited(press);
        await tester.pump(const Duration(milliseconds: 100));
      }

      await after(
        rig.controller.playTracks([_track('a.mp3'), _track('b.mp3')]),
      );
      await after(rig.session.pause());
      expect(rig.controller.playing, isFalse);
      call = true;

      for (final press in [
        rig.session.play,
        rig.session.skipToNext,
        rig.session.skipToPrevious,
        () => rig.session.skipToQueueItem(1),
      ]) {
        await after(press());
        expect(rig.controller.playing, isFalse);
        expect(rig.controller.queue.index, 0);
        expect(rig.artist, 'Can’t play during a call');
        await tester.pump(PortaMediaSession.noticeFor);
        expect(rig.artist, 'Artist');
      }

      // Moving in the song makes no sound, so it still works.
      await after(rig.session.seek(const Duration(seconds: 5)));
      expect(rig.artist, 'Artist');

      call = false;
      await after(rig.session.play());
      expect(rig.controller.playing, isTrue);
    });

    test('a call does not hold back a skip while music plays', () async {
      final rig = _Rig(onCall: () async => true);
      await rig.play([_track('a.mp3'), _track('b.mp3')]);
      await rig.session.skipToNext();
      await _settle();
      expect(rig.controller.queue.index, 1);
    });

    test('Android is asked whether a call is on', () async {
      const channel = MethodChannel('porta/sound');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      expect(await inCall(), isFalse);
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => call.method == 'call',
      );
      expect(await inCall(), isTrue);
      messenger.setMockMethodCallHandler(channel, null);
    });

    test('the heart does not become X while the next song loads', () async {
      final rig = _Rig()..session.attachLibrary(LocalLibrary());
      await rig.play([_track('a.mp3'), _track('b.mp3')]);
      final last = <String>{};
      final watch = rig.session.playbackState.listen(
        (state) => last.add(state.controls.last.androidIcon),
      );
      await rig.controller.next();
      await _settle();
      expect(rig.controller.playing, isTrue);
      await rig.controller.previous();
      await _settle();
      expect(rig.controller.title, 'a');
      rig.players.last.finish();
      await _settle();
      expect(rig.controller.title, 'b');
      expect(rig.controller.playing, isTrue);
      expect(last, {_heart});

      // After the last song nothing follows, so X takes over.
      rig.players.last.finish();
      await _settle();
      await watch.cancel();
      expect(rig.icons.last, _close);
    });

    test('X shows without a library and for a Haven file', () async {
      final rig = _Rig();
      await rig.play([_track('a.mp3')]);
      expect(rig.icons.last, _close);

      rig.session.attachLibrary(rig.library);
      expect(rig.icons.last, _heart);
      await rig.play([_track('p.mp3', scheme: SelectedFile.privateScheme)]);
      expect(rig.controller.private, isTrue);
      expect(rig.controller.playing, isTrue);
      expect(rig.icons.last, _close);
    });

    test(
      'the heart changes Favorites and follows changes made in the app',
      () async {
        final rig = _Rig();
        rig.session.attachLibrary(rig.library);
        final track = _track('a.mp3');
        await rig.play([track]);

        final name =
            rig.session.playbackState.value.controls.last.customAction!;
        await rig.session.customAction(name.name);
        expect(rig.library.isFavorite(track.libraryFile), isTrue);
        expect(rig.icons.last, _filledHeart);

        await rig.library.toggleFavorite(track.libraryFile);
        expect(rig.icons.last, _heart);
      },
    );

    test('X closes the notification once, pausing does not', () async {
      var closed = 0;
      final rig = _Rig(onNothingToPlay: () async => closed++);
      await rig.play([_track('a.mp3')]);
      await rig.controller.pause();
      expect(closed, 0);
      await rig.session.stop();
      await _settle();
      expect(closed, 1);
      expect(rig.session.mediaItem.value, isNull);
    });

    test('skip back uses the time set in Audio settings', () async {
      final rig = _Rig();
      await rig.play([_track('a.mp3')]);
      rig.players.last.advance(const Duration(seconds: 60));
      final control = rig.session.playbackState.value.controls[3];
      expect(control.action, MediaAction.rewind);
      await rig.session.rewind();
      expect(
        rig.players.last.seeks.last,
        const Duration(seconds: 60) - rig.store.skipBack,
      );
    });

    test('creating the audio library connects Favorites', () async {
      final rig = _Rig();
      final services = AudioServices(
        store: rig.store,
        controller: rig.controller,
        mediaSession: rig.session,
      );
      await rig.play([_track('a.mp3')]);
      final audioLibrary = services.library(library: rig.library);
      addTearDown(audioLibrary.dispose);
      expect(rig.icons.last, _heart);
    });
  });

  group('lyrics', () {
    final synced = parseLyrics('[00:10.00]First\n[00:20.00]\n[00:30.00]Third');

    test(
      'the line being sung replaces the artist, which fills the gaps',
      () async {
        final rig = _Rig(lyrics: (_) async => synced);
        await rig.play([_track('a.mp3')]);
        expect(rig.artist, 'Artist');
        rig.players.last.advance(const Duration(seconds: 12));
        expect(rig.artist, 'First');
        expect(rig.session.mediaItem.value?.title, 'a');
        rig.players.last.advance(const Duration(seconds: 10));
        expect(rig.artist, 'Artist');
        rig.players.last.advance(const Duration(seconds: 10));
        expect(rig.artist, 'Third');
      },
    );

    test('a saved timing correction applies', () async {
      final rig = _Rig(lyrics: (_) async => synced);
      final track = _track('a.mp3');
      await rig.store.setLyricsTiming(
        track.reference,
        const LyricsTiming(Duration(seconds: 5)),
      );
      await rig.play([track]);
      rig.players.last.advance(const Duration(seconds: 12));
      expect(rig.artist, 'Artist');
      rig.players.last.advance(const Duration(seconds: 4));
      expect(rig.artist, 'First');
    });

    test('plain lyrics leave the artist', () async {
      final rig = _Rig(lyrics: (_) async => parseLyrics('One\nTwo'));
      await rig.play([_track('a.mp3')]);
      rig.players.last.advance(const Duration(seconds: 12));
      expect(rig.artist, 'Artist');
    });

    test('a Haven file never has its lyrics read', () async {
      var reads = 0;
      final rig = _Rig(
        lyrics: (_) async {
          reads++;
          return synced;
        },
      );
      rig.session.attachLibrary(rig.library);
      await rig.play([_track('p.mp3', scheme: SelectedFile.privateScheme)]);
      rig.players.last.advance(const Duration(seconds: 12));
      await _settle();
      expect(rig.artist, isNull);
      expect(reads, 0);
    });

    test('lyrics that arrive late for an earlier song are ignored', () async {
      final slow = Completer<Lyrics?>();
      final rig = _Rig(
        lyrics: (track) =>
            track.title == 'a' ? slow.future : Future.value(null),
      );
      await rig.play([_track('a.mp3'), _track('b.mp3')]);
      await rig.controller.next();
      await _settle();
      slow.complete(synced);
      await _settle();
      rig.players.last.advance(const Duration(seconds: 12));
      expect(rig.session.mediaItem.value?.title, 'b');
      expect(rig.artist, 'Artist');
    });

    test('lyrics added while the song plays show at once', () async {
      late final _Rig rig;
      rig = _Rig(
        lyrics: (track) async {
          final saved = rig.store.addedLyricsFor(track.reference);
          return saved == null ? null : parseLyrics(saved.text);
        },
      );
      final track = _track('a.mp3');
      await rig.play([track]);
      rig.players.last.advance(const Duration(seconds: 12));
      expect(rig.artist, 'Artist');
      await rig.store.setAddedLyrics(track.reference, '[00:01.00]New line');
      rig.players.last.advance(const Duration(seconds: 1));
      await _settle();
      expect(rig.artist, 'New line');
    });

    test('other lyrics chosen or written are read again', () async {
      var revision = 0;
      var line = 'First';
      late final _Rig rig;
      rig = _Rig(
        lyrics: (track) async => parseLyrics(
          '[00:01.00]${rig.store.lyricsSource(track.reference)?.name ?? line}',
        ),
        lyricsRevision: () => revision,
      );
      final track = _track('a.mp3');
      await rig.play([track]);
      Future<void> on() async {
        rig.players.last.advance(const Duration(seconds: 12));
        await _settle();
      }

      await on();
      expect(rig.artist, 'First');
      line = 'Written';
      revision++;
      await on();
      expect(rig.artist, 'Written');
      await rig.store.setLyricsSource(track.reference, LyricsSource.song);
      await on();
      expect(rig.artist, 'song');
    });
  });

  test(
    'every song gets its own cover file, and old ones are removed',
    () async {
      final folder = Directory.systemTemp.createTempSync('porta-covers');
      addTearDown(() => folder.deleteSync(recursive: true));
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (_) async => folder.path);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      final rig = _Rig(
        artwork: (track) async => Uint8List.fromList(track.title.codeUnits),
      );
      final names = ['a', 'b', 'c', 'd'];
      await rig.controller.playTracks([
        for (final n in names) _track('$n.mp3'),
      ]);
      final seen = <Uri>{};
      for (final name in names) {
        for (var i = 0; i < 200; i++) {
          final item = rig.session.mediaItem.value;
          if (item?.title == name && item?.artUri != null) break;
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        final art = rig.session.mediaItem.value!.artUri!;
        expect(File.fromUri(art).readAsStringSync(), name);
        expect(
          seen.add(art),
          isTrue,
          reason: 'a reused name shows an old cover',
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));
        if (name != names.last) await rig.controller.next();
      }
      expect(folder.listSync(), hasLength(2));
    },
  );

  test('release builds keep every icon the notification names', () {
    const res = 'android/app/src/main/res';
    final source = File('lib/features/media/android_media_session.dart')
        .readAsStringSync();
    final kept = RegExp('tools:keep="([^"]*)"')
        .firstMatch(File('$res/raw/keep.xml').readAsStringSync())![1]!
        .split(',')
        .map((rule) => RegExp('^${rule.trim().replaceAll('*', '.*')}\$'));
    final own = RegExp("'drawable/([a-z_]+)'")
        .allMatches(source)
        .map((match) => match[1]!)
        .toSet();
    expect(own, contains('porta_notification'));
    for (final name in own) {
      expect(
        File('$res/drawable/$name.xml').existsSync(),
        isTrue,
        reason: name,
      );
    }
    for (final name in {
      for (final name in own) 'drawable/$name',
      MediaControl.play.androidIcon,
      MediaControl.pause.androidIcon,
      MediaControl.skipToNext.androidIcon,
      MediaControl.skipToPrevious.androidIcon,
    }) {
      expect(kept.any((rule) => rule.hasMatch('@$name')), isTrue, reason: name);
    }
  });
}
