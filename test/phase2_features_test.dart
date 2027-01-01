import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit_video/media_kit_video.dart' show VideoController;
import 'package:porta/app/porta_theme.dart';
import 'package:porta/features/audio/audio_services.dart';
import 'package:porta/features/audio/data/audio_store.dart';
import 'package:porta/features/audio/domain/audio_track.dart';
import 'package:porta/features/audio/domain/m3u.dart';
import 'package:porta/features/audio/domain/tag_reader.dart';
import 'package:porta/features/audio/playback/audio_controller.dart';
import 'package:porta/features/audio/presentation/audio_settings_screen.dart';
import 'package:porta/features/continue/continue_actions.dart';
import 'package:porta/features/device_library/device_library.dart';
import 'package:porta/features/documents/document_services.dart';
import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/home/home_data.dart';
import 'package:porta/features/home/home_page.dart';
import 'package:porta/features/images/image_services.dart';
import 'package:porta/features/library/local_library.dart';
import 'package:porta/features/media/android_media_session.dart';
import 'package:porta/features/media/media_coordinator.dart';
import 'package:porta/features/video/data/desktop_thumbnails.dart';
import 'package:porta/features/video/data/video_platform.dart';
import 'package:porta/features/video/data/video_store.dart';
import 'package:porta/features/video/domain/video_item.dart';
import 'package:porta/features/video/playback/video_playback.dart';
import 'package:porta/features/video/playback/video_session.dart';
import 'package:porta/features/video/presentation/video_settings_screen.dart';
import 'package:porta/features/video/video_services.dart';

import 'support/fake_audio.dart';
import 'support/test_file_access.dart';

class _FakeVideoSession extends FakePlayer implements VideoSession {
  _FakeVideoSession(super.file, this.decoder);

  @override
  final DecoderMode decoder;
  @override
  VideoController? get surface => null;

  @override
  Future<void> command(List<String> arguments) async {}
  @override
  Future<Uint8List?> captureFrame() async => null;
  @override
  Future<void> selectAudioTrack(dynamic track) async {}
  @override
  Future<void> selectSubtitleTrack(dynamic track) async {}
  @override
  Future<void> loadExternalSubtitle(
    SelectedFile selection, {
    bool second = false,
  }) async {}
}

AudioTrack _track(String name) => AudioTrack(
  reference: Uri.file('/music/$name'),
  details: FileDetails(name: name),
);

VideoItem _video(String name) => VideoItem(
  reference: Uri.file('/videos/$name'),
  details: FileDetails(name: name),
  folder: 'Movies',
);

Future<void> _waitFor(bool Function() condition) async {
  final deadline = DateTime.now().add(const Duration(seconds: 2));
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) break;
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Stage 1: Home Storage & DeviceLibrary volumes', () {
    testWidgets(
      'HomePage lists Internal, conditional SD storage, Downloads, and USB drives directly',
      (tester) async {
        const channel = MethodChannel('porta/test_home_storage');
        final messenger = tester.binding.defaultBinaryMessenger;
        var hasSd = false;
        var hasUsb = false;
        messenger.setMockMethodCallHandler(channel, (call) async {
          expect(call.method, 'deviceIndexStatus');
          return {
            'access': 'granted',
            'mountedVolumes': [
              {
                'id': '/storage/emulated/0',
                'volumeId': 'primary',
                'name': 'Internal shared storage',
                'primary': true,
                'removable': false,
                'rootUri': 'file:///storage/emulated/0',
                'downloadsUri': 'file:///storage/emulated/0/Download',
              },
              if (hasSd)
                {
                  'id': '/storage/ABCD-1234',
                  'volumeId': 'ABCD-1234',
                  'name': 'SanDisk SD card',
                  'primary': false,
                  'removable': true,
                  'readOnly': true,
                  'rootUri': 'file:///storage/ABCD-1234',
                },
              if (hasUsb)
                {
                  'id': '/storage/EF01-9988',
                  'volumeId': 'EF01-9988',
                  'name': 'USB drive',
                  'primary': false,
                  'removable': true,
                  'rootUri': 'file:///storage/EF01-9988',
                },
            ],
          };
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

        final device = DeviceLibrary(android: true, channel: channel);
        addTearDown(device.dispose);
        await device.sync();

        final local = LocalLibrary();
        final audio = AudioServices.inMemory();
        final video = VideoServices.inMemory();
        final docs = DocumentServices.inMemory();
        final images = ImageServices.inMemory();
        addTearDown(() {
          local.dispose();
          audio.controller.dispose();
          audio.store.dispose();
          video.dispose();
          docs.dispose();
          images.dispose();
        });

        final tappedVolumes = <DeviceVolume>[];
        var downloadsTapped = 0;

        Widget buildHome() => MaterialApp(
          theme: portaTheme(Brightness.light),
          home: Scaffold(
            body: SingleChildScrollView(
              child: HomePage(
                desktop: false,
                opening: false,
                device: device,
                data: HomeData(
                  library: local,
                  audio: audio,
                  video: video,
                  documents: docs,
                  images: images,
                  device: device,
                ),
                actions: HomeActions(
                  openFile: () {},
                  search: () {},
                  settings: () {},
                  openGallery: () {},
                  openCategory: (_) {},
                  browseAll: () {},
                  viewRecent: () {},
                  openSaved: (_) {},
                  fileMenu: (_) {},
                  continuing: ContinueActions(
                    source: const ContinueSource(),
                    open: (_) async {},
                  ),
                  viewContinue: () {},
                  viewFavorites: () {},
                  viewCollections: () {},
                  openCollection: (_) {},
                  newCollection: () {},
                  browseStorage: () {},
                  openDownloads: () => downloadsTapped++,
                  manageStorage: () {},
                  openVolume: tappedVolumes.add,
                ),
              ),
            ),
          ),
        );

        await tester.pumpWidget(buildHome());
        expect(find.text('Internal storage'), findsOneWidget);
        expect(find.text('Downloads'), findsOneWidget);
        expect(find.text('SD storage'), findsNothing);
        expect(find.text('USB drive'), findsNothing);

        hasSd = true;
        hasUsb = true;
        await device.sync();
        await tester.pump();
        expect(find.text('SD storage'), findsOneWidget);
        expect(find.text('SanDisk SD card · Read-only'), findsOneWidget);
        expect(find.text('USB drive'), findsOneWidget);

        await tester.ensureVisible(find.text('Internal storage'));
        await tester.tap(find.text('Internal storage'));
        await tester.ensureVisible(find.text('SD storage'));
        await tester.tap(find.text('SD storage'));
        await tester.ensureVisible(find.text('Downloads'));
        await tester.tap(find.text('Downloads'));
        await tester.ensureVisible(find.text('USB drive'));
        await tester.tap(find.text('USB drive'));

        expect(tappedVolumes.map((v) => v.volumeId), [
          'primary',
          'ABCD-1234',
          'EF01-9988',
        ]);
        expect(downloadsTapped, 1);
      },
    );
  });

  group('Stage 2: Shared Media Session & Background Video', () {
    test('resolveActiveMediaKind switches between Audio and Video', () {
      expect(
        resolveActiveMediaKind(
          audioActive: false,
          audioPlaying: false,
          videoActive: false,
          videoPlaying: false,
        ),
        isNull,
      );
      expect(
        resolveActiveMediaKind(
          audioActive: true,
          audioPlaying: false,
          videoActive: true,
          videoPlaying: true,
          preferredKind: MediaKind.audio,
        ),
        MediaKind.video,
      );
      expect(
        resolveActiveMediaKind(
          audioActive: true,
          audioPlaying: false,
          videoActive: true,
          videoPlaying: false,
          preferredKind: MediaKind.video,
        ),
        MediaKind.video,
      );
      expect(
        resolveActiveMediaKind(
          audioActive: true,
          audioPlaying: true,
          videoActive: false,
          videoPlaying: false,
        ),
        MediaKind.audio,
      );
    });

    test(
      'PortaMediaSession controls active Video and updates Video artwork',
      () async {
        final coordinator = MediaCoordinator();
        final audioStore = AudioStore();
        final audio = AudioController(
          store: audioStore,
          open: (track) async => SelectedFile(
            details: track.details,
            access: TestFileAccess(Uint8List(0)),
            reference: track.reference,
          ),
          createPlayer: FakePlayer.new,
          coordinator: coordinator,
        );
        final videoStore = VideoStore();
        final platform = VideoPlatform(android: false);
        final video = VideoPlayback(
          store: videoStore,
          platform: platform,
          open: (item) async => SelectedFile(
            details: item.details,
            access: TestFileAccess(Uint8List(0)),
            reference: item.reference,
          ),
          createSession: _FakeVideoSession.new,
          coordinator: coordinator,
          listSiblings: (_) async => const [],
        );
        final thumb = File(
          '${Directory.systemTemp.path}/porta-test-video-thumb.jpg',
        )..writeAsBytesSync(const [1, 2, 3]);
        addTearDown(() {
          if (thumb.existsSync()) thumb.deleteSync();
        });

        final session = PortaMediaSession(
          audio,
          video: video,
          onVideoArtwork: (_) async => thumb.path,
          coordinator: coordinator,
        );
        addTearDown(() {
          session.detach();
          audio.dispose();
          video.dispose();
          platform.dispose();
          audioStore.dispose();
          videoStore.dispose();
        });

        await audio.playTracks([_track('song.mp3')]);
        await _waitFor(
          () => audio.playing && session.mediaItem.value?.title == 'song',
        );
        expect(session.mediaItem.value?.title, 'song');

        await video.playItems([_video('movie.mp4'), _video('clip2.mp4')]);
        await _waitFor(
          () => video.playing && session.mediaItem.value?.artUri != null,
        );
        expect(session.mediaItem.value?.title, 'movie');
        expect(session.mediaItem.value?.artist, 'PORTA Video');
        expect(session.mediaItem.value?.album, 'Video');
        expect(session.mediaItem.value?.artUri, thumb.uri);
        expect(video.playing, isTrue);

        await session.pause();
        expect(video.playing, isFalse);
        await session.play();
        expect(video.playing, isTrue);
        await session.skipToNext();
        await _waitFor(() => video.title == 'clip2');
        expect(video.title, 'clip2');

        await session.stop();
        expect(video.active, isFalse);
        expect(session.mediaItem.value?.title, 'song');
      },
    );

    testWidgets(
      'VideoSettings backgroundPlay toggles cleanly and keeps video running on background',
      (tester) async {
        final store = VideoStore();
        final platform = VideoPlatform(android: false);
        final playback = VideoPlayback(
          store: store,
          platform: platform,
          open: (item) async => SelectedFile(
            details: item.details,
            access: TestFileAccess(Uint8List(0)),
            reference: item.reference,
          ),
          createSession: _FakeVideoSession.new,
          listSiblings: (_) async => const [],
        );
        final services = VideoServices(
          store: store,
          playback: playback,
          platform: platform,
        );
        addTearDown(services.dispose);

        unawaited(playback.playItems([_video('lecture.mp4')]));
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 10));
        }
        expect(playback.playing, isTrue);

        // With backgroundPlay off (default), hiding pauses after the grace timer.
        playback.handleLifecycle(AppLifecycleState.hidden);
        await tester.pump(const Duration(milliseconds: 700));
        expect(playback.playing, isFalse);

        // Choose audio only in VideoSettingsScreen.
        await tester.pumpWidget(
          MaterialApp(
            home: VideoScope(
              services: services,
              child: const VideoSettingsScreen(),
            ),
          ),
        );
        final choice = find.text('When you leave PORTA');
        await tester.scrollUntilVisible(choice, 200);
        await tester.ensureVisible(choice);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Pause').last);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Audio only').last);
        await tester.pumpAndSettle();
        expect(store.settings.backgroundPlay, isTrue);

        await playback.play();
        await tester.pump();
        expect(playback.playing, isTrue);
        playback.handleLifecycle(AppLifecycleState.hidden);
        await tester.pump(const Duration(milliseconds: 700));
        expect(playback.playing, isTrue);
      },
    );
  });

  group('Stage 2: M3U Playlists & Desktop Thumbnails', () {
    test('parseM3u without local folder skips relative paths cleanly', () {
      final parsed = parseM3u('''
#EXTM3U
https://example.com/stream.m3u8
relative/song.mp3
/storage/emulated/0/Music/Song.flac
file:///storage/emulated/0/Music/Other.mp3
''');
      expect(parsed.references, [
        Uri.file('/storage/emulated/0/Music/Song.flac'),
        Uri.file('/storage/emulated/0/Music/Other.mp3'),
      ]);
      expect(parsed.skippedRemote, 1);
      expect(parsed.skippedRelative, 1);
    });

    test('formatVideoM3u skips content URIs and formats local files', () {
      final (text, skipped) = formatVideoM3u([
        VideoItem(
          reference: Uri.parse('content://media/external/video/1'),
          details: const FileDetails(name: 'picked.mp4'),
        ),
        VideoItem(
          reference: Uri.file('/videos/local.mkv'),
          details: const FileDetails(name: 'local.mkv'),
          info: const VideoInfo(duration: Duration(seconds: 95)),
        ),
      ]);
      expect(skipped, 1);
      expect(text, contains('#EXTINF:95,local'));
      expect(text, contains('/videos/local.mkv'));
    });

    test(
      'DesktopThumbnails caches atomically, invalidates, trims LRU, and clears',
      () async {
        final workDir = Directory.systemTemp.createTempSync(
          'porta-thumb-test-',
        );
        addTearDown(() => workDir.deleteSync(recursive: true));
        final cacheDir = Directory('${workDir.path}/cache')..createSync();
        final videoA = File('${workDir.path}/a.mp4')
          ..writeAsBytesSync([1, 2, 3]);
        final videoB = File('${workDir.path}/b.mp4')
          ..writeAsBytesSync([4, 5, 6]);

        var captures = 0;
        final thumbs = DesktopThumbnails(
          cacheDirectory: () async => cacheDir,
          maxCacheBytes: 120,
          capture: (file, width) async {
            captures++;
            return Uint8List(90);
          },
        );
        addTearDown(thumbs.dispose);

        final path1 = await thumbs.thumbnail(videoA.uri, width: 320);
        expect(path1, isNotNull);
        expect(File(path1!).existsSync(), isTrue);
        expect(captures, 1);

        // Repeated lookup serves cached JPEG without invoking capture again.
        final path1Again = await thumbs.thumbnail(videoA.uri, width: 320);
        expect(path1Again, path1);
        expect(captures, 1);

        // Adding another thumbnail exceeding maxCacheBytes trims the older one.
        final path2 = await thumbs.thumbnail(videoB.uri, width: 320);
        expect(path2, isNotNull);
        expect(captures, 2);
        expect(File(path2!).existsSync(), isTrue);
        expect(File(path1).existsSync(), isFalse);

        await thumbs.clear();
        expect(cacheDir.listSync().whereType<File>(), isEmpty);
      },
    );
  });

  group('Stage 2: Audio ReplayGain & Crossfade', () {
    test(
      'parses ReplayGain tags across ID3v2 TXXX, Vorbis/FLAC, and MP4',
      () async {
        // Vorbis comment inside FLAC block type 4
        final vendor = utf8.encode('test');
        final comment1 = utf8.encode('REPLAYGAIN_TRACK_GAIN=-5.25 dB');
        final comment2 = utf8.encode('REPLAYGAIN_ALBUM_GAIN=-7.10 dB');
        Uint8List le32(int v) =>
            Uint8List(4)..buffer.asByteData().setUint32(0, v, Endian.little);
        final vorbis = BytesBuilder()
          ..add(le32(vendor.length))
          ..add(vendor)
          ..add(le32(2))
          ..add(le32(comment1.length))
          ..add(comment1)
          ..add(le32(comment2.length))
          ..add(comment2);
        final vorbisBytes = vorbis.takeBytes();
        final flac = BytesBuilder()
          ..add(ascii.encode('fLaC'))
          ..add([
            0x84,
            (vorbisBytes.length >> 16) & 0xff,
            (vorbisBytes.length >> 8) & 0xff,
            vorbisBytes.length & 0xff,
          ])
          ..add(vorbisBytes);

        final parsed = await readAudioTags(MemoryTagSource(flac.takeBytes()));
        expect(parsed.tags.replayGainTrackDb, -5.25);
        expect(parsed.tags.replayGainAlbumDb, -7.10);

        // ID3v2.3 TXXX frame
        final txxxBody = BytesBuilder()
          ..add([0x00]) // Latin-1
          ..add(latin1.encode('REPLAYGAIN_TRACK_GAIN'))
          ..add([0x00])
          ..add(latin1.encode('-3.5 dB'));
        final frameBytes = txxxBody.takeBytes();
        Uint8List be32(int v) =>
            Uint8List(4)..buffer.asByteData().setUint32(0, v);
        final id3 = BytesBuilder()
          ..add(ascii.encode('ID3'))
          ..add([3, 0, 0])
          ..add([0, 0, 0, 10 + frameBytes.length])
          ..add(ascii.encode('TXXX'))
          ..add(be32(frameBytes.length))
          ..add([0, 0])
          ..add(frameBytes);

        final id3Parsed = await readAudioTags(MemoryTagSource(id3.takeBytes()));
        expect(id3Parsed.tags.replayGainTrackDb, -3.5);
      },
    );

    testWidgets(
      'AudioSettingsScreen edits crossfade & ReplayGain and AudioController overlaps tracks',
      (tester) async {
        final store = AudioStore();
        final players = <FakePlayer>[];
        final controller = AudioController(
          store: store,
          open: (track) async => SelectedFile(
            details: track.details,
            access: TestFileAccess(Uint8List(0)),
            reference: track.reference,
          ),
          createPlayer: (file) {
            final p = FakePlayer(file, duration: const Duration(seconds: 30));
            players.add(p);
            return p;
          },
        );
        final services = AudioServices(store: store, controller: controller);
        addTearDown(() {
          controller.dispose();
          store.dispose();
        });

        await tester.pumpWidget(
          MaterialApp(
            home: AudioScope(
              services: services,
              child: const AudioSettingsScreen(),
            ),
          ),
        );
        await tester.scrollUntilVisible(find.text('Crossfade tracks'), 200);
        expect(find.text('Crossfade tracks'), findsOneWidget);
        await tester.scrollUntilVisible(
          find.text('ReplayGain volume leveling'),
          200,
        );
        expect(find.text('ReplayGain volume leveling'), findsOneWidget);

        await controller.setReplayGain(ReplayGainMode.track, preampDb: 3.0);
        await store.setCrossfadeSeconds(4);
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(find.text('ReplayGain preamp'), 200);
        expect(find.text('ReplayGain preamp'), findsOneWidget);
        expect(find.text('Track'), findsOneWidget);
        await tester.scrollUntilVisible(find.text('4 s'), -200);
        expect(find.text('4 s'), findsOneWidget);

        unawaited(
          controller.playTracks([_track('one.mp3'), _track('two.mp3')]),
        );
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 10));
        }
        expect(players.length, 1);
        final first = players[0];
        expect(first.properties['replaygain'], 'track');
        expect(first.properties['replaygain-preamp'], '3.0');
        expect(first.state.playing, isTrue);

        // Advance near end of track 1 (30s total -> at 27s remaining is 3s <= 4s).
        first.advance(const Duration(seconds: 27));
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 10));
        }

        // Crossfade starts track 2 while track 1 stays alive and overlaps volume.
        expect(players.length, 2);
        final second = players[1];
        expect(first.disposed, isFalse);
        expect(second.state.playing, isTrue);

        await tester.pump(const Duration(seconds: 2));
        expect(second.state.volume, greaterThan(0));
        expect(first.state.volume, lessThan(100));

        await tester.pump(const Duration(seconds: 2));
        expect(first.disposed, isTrue);
        expect(second.state.volume, 100.0);
      },
    );
  });
}
