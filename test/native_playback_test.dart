// Opt in on a Linux host with libmpv: PORTA_NATIVE_MEDIA_TEST=1 flutter test
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/media/playback_session.dart';
import 'package:porta/features/video/data/desktop_thumbnails.dart';

void main() {
  final enabled =
      Platform.isLinux &&
      Platform.environment['PORTA_NATIVE_MEDIA_TEST'] == '1';

  for (final extension in ['wav', 'mp3', 'flac', 'opus', 'm4a']) {
    test('libmpv decodes and advances real $extension audio', () async {
      final source = _TestMediaAccess('test/fixtures/media/tone.$extension');
      final session = _session(source);
      addTearDown(() async {
        session.dispose();
        await session.closed;
        expect(source.releases, source.opens);
      });
      await session.open();
      await _waitFor(() => session.status != PlaybackStatus.loading);
      expect(session.status, PlaybackStatus.ready, reason: session.error);
      await _waitFor(() => session.state.duration.inSeconds >= 1);

      await session.togglePlay();
      await _waitFor(() => session.state.position.inMilliseconds > 0);
      await session.pause();
      await _waitFor(() => !session.state.playing);
      final paused = session.state.position;
      await Future<void>.delayed(const Duration(milliseconds: 140));
      expect(
        session.state.position.inMilliseconds,
        closeTo(paused.inMilliseconds, 120),
      );

      await session.seek(const Duration(milliseconds: 1050));
      await _waitFor(() => session.state.position.inMilliseconds >= 850);
      await session.setVolume(30);
      await session.setRate(1.5);
      await _waitFor(
        () => session.state.volume == 30 && session.state.rate == 1.5,
      );
      await session.togglePlay();
      await _waitFor(
        () => session.status == PlaybackStatus.ended && source.releases == 1,
      );
      await session.togglePlay();
      await _waitFor(
        () => session.status == PlaybackStatus.ready && session.state.playing,
      );
      expect(source.opens, 2);
    }, skip: !enabled);
  }

  test(
    'background-enabled audio advances after the app loses foreground',
    () async {
      final source = _TestMediaAccess('test/fixtures/media/tone.wav');
      final session = PlaybackSession(
        SelectedFile(
          details: const FileDetails(name: 'tone.wav'),
          access: source,
        ),
        backgroundAudio: true,
      );
      addTearDown(() async {
        session.dispose();
        await session.closed;
        expect(source.releases, source.opens);
      });
      await session.open();
      await _waitFor(() => session.status == PlaybackStatus.ready);
      await session.play();
      session.setForeground(false);
      await _waitFor(
        () => session.state.position >= const Duration(milliseconds: 200),
      );
      expect(session.state.playing, isTrue);
      await session.stop();
      expect(session.state.playing, isFalse);
      expect(source.releases, 1);
    },
    skip: !enabled,
  );

  for (final extension in ['mp4', 'webm', 'mkv', 'mov', 'avi']) {
    test(
      'libmpv decodes real $extension video and releases the source',
      () async {
        final source = _TestMediaAccess('test/fixtures/media/video.$extension');
        final session = _session(source, video: true);
        addTearDown(() async {
          session.dispose();
          await session.closed;
          expect(source.releases, source.opens);
        });
        await session.open();
        await _waitFor(() => session.status != PlaybackStatus.loading);
        expect(session.status, PlaybackStatus.ready, reason: session.error);
        await session.togglePlay();
        await _waitFor(
          () =>
              session.state.videoParams.w == 96 &&
              session.state.videoParams.h == 64,
          'decoded dimensions',
        );
        await _waitFor(
          () => session.state.position.inMilliseconds > 0,
          'video advancement',
        );
        await session.pause();
        expect(session.state.playing, isFalse);
        await session.seek(const Duration(milliseconds: 800));
        await _waitFor(
          () => session.state.position.inMilliseconds >= 700,
          "video seek",
        );
      },
      skip: !enabled,
    );
  }

  test(
    'selects embedded audio, embedded subtitles, SRT and VTT on a real video',
    () async {
      final session = _session(
        _TestMediaAccess('test/fixtures/media/video.mkv'),
        video: true,
      );
      addTearDown(() async {
        session.dispose();
        await session.closed;
      });
      await session.open();
      await _waitFor(() => session.status == PlaybackStatus.ready);
      final alternate = session.state.tracks.audio.singleWhere(
        (track) => track.title == 'Secondary tone',
      );
      await session.selectAudioTrack(alternate);
      expect(session.state.track.audio.id, alternate.id);
      final embedded = session.state.tracks.subtitle.singleWhere(
        (track) => track.title == 'Embedded captions',
      );
      await session.selectSubtitleTrack(embedded);
      await session.seek(const Duration(milliseconds: 800));
      await _waitFor(
        () => session.state.subtitle.join(' ').contains('Porta SRT caption'),
      );

      for (final extension in ['srt', 'vtt']) {
        final filename = 'captions.$extension';
        await session.loadExternalSubtitle(
          SelectedFile(
            details: FileDetails(name: filename),
            access: LocalFileAccess('test/fixtures/media/$filename'),
          ),
        );
        await _waitFor(
          () => session.state.tracks.subtitle.any(
            (track) => track.title == filename,
          ),
        );
        await session.seek(const Duration(milliseconds: 1100));
        final expected = 'Porta ${extension.toUpperCase()} caption';
        await _waitFor(
          () => session.state.subtitle.join(' ').contains(expected),
        );
        expect(session.error, isNull);
      }
    },
    skip: !enabled,
  );

  test('libmpv reports an invalid or unavailable source safely', () async {
    final temp = await Directory.systemTemp.createTemp('porta-media-test');
    addTearDown(() => temp.delete(recursive: true));
    final corrupted = await File('${temp.path}/broken.wav')
        .writeAsString('RIFF0000WAVE');
    final source = _TestMediaAccess(corrupted.path);
    final session = _session(source);
    addTearDown(() async {
      session.dispose();
      await session.closed;
    });
    await session.open();
    await _waitFor(
      () => session.status == PlaybackStatus.failed && source.releases == 1,
    );
    expect(session.error, contains('could not decode'));
  }, skip: !enabled);

  test(
    'DesktopThumbnails extracts a real JPEG frame offline with libmpv',
    () async {
      final cache = await Directory.systemTemp.createTemp('porta-native-thumb');
      addTearDown(() => cache.delete(recursive: true));
      final thumbs = DesktopThumbnails(cacheDirectory: () async => cache);
      addTearDown(thumbs.dispose);
      final source = File('test/fixtures/media/video.mp4').absolute;
      final path = await thumbs.thumbnail(source.uri, width: 160);
      expect(path, isNotNull);
      final output = File(path!);
      expect(await output.exists(), isTrue);
      final bytes = await output.readAsBytes();
      expect(bytes.length, greaterThan(100));
      // JPEG SOI marker 0xFF 0xD8
      expect(bytes[0], 0xff);
      expect(bytes[1], 0xd8);
    },
    skip: !enabled,
  );

  test('a DesktopThumbnails frame skips a black opening', () async {
    final cache = await Directory.systemTemp.createTemp('porta-native-thumb');
    addTearDown(() => cache.delete(recursive: true));
    final thumbs = DesktopThumbnails(cacheDirectory: () async => cache);
    addTearDown(thumbs.dispose);
    // 0.4 s of black, then red.
    final source = File('test/fixtures/media/dark_start.mp4').absolute;
    final path = await thumbs.thumbnail(source.uri, width: 160);
    expect(path, isNotNull);
    final codec = await ui.instantiateImageCodec(
      await File(path!).readAsBytes(),
    );
    final image = (await codec.getNextFrame()).image;
    addTearDown(image.dispose);
    final pixels = (await image.toByteData())!;
    expect(pixels.getUint8(0), greaterThan(180), reason: 'red');
    expect(pixels.getUint8(1), lessThan(70), reason: 'green');
  }, skip: !enabled);
}

PlaybackSession _session(_TestMediaAccess access, {bool video = false}) =>
    PlaybackSession(
      video: video,
      SelectedFile(
        details: const FileDetails(name: 'test audio'),
        access: access,
      ),
    );

Future<void> _waitFor(
  bool Function() condition, [
  String stage = "playback state",
]) async {
  final deadline = DateTime.now().add(const Duration(seconds: 18));
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('Timed out waiting for $stage.');
    }
    await Future<void>.delayed(const Duration(milliseconds: 25));
  }
}

class _TestMediaAccess extends LocalFileAccess {
  _TestMediaAccess(super.path);

  int opens = 0;
  int releases = 0;

  @override
  Future<MediaLease> openMedia() async {
    final source = await super.openMedia();
    opens++;
    return MediaLease(source.uri, release: () async => releases++);
  }
}
