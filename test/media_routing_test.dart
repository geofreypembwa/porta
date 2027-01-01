import 'package:flutter_test/flutter_test.dart';
import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/files/file_router.dart';
import 'package:porta/features/media/media_format.dart';

import 'support/test_file_access.dart';

void main() {
  const fixtures = {
    'wav': MediaFormat.wav,
    'mp3': MediaFormat.mp3,
    'flac': MediaFormat.flac,
    'opus': MediaFormat.oggAudio,
    'm4a': MediaFormat.m4a,
  };
  for (final fixture in fixtures.entries) {
    test('routes real ${fixture.key} despite misleading metadata', () async {
      final selection = SelectedFile(
        details: const FileDetails(name: 'track.jpg', mimeType: 'image/jpeg'),
        access: LocalFileAccess('test/fixtures/media/tone.${fixture.key}'),
      );
      final route = await routeFile(selection);
      expect((route as MediaRoute).format, fixture.value);
    });
  }

  const videos = {
    'mp4': MediaFormat.mp4,
    'webm': MediaFormat.webm,
    'mkv': MediaFormat.matroska,
    'mov': MediaFormat.mov,
    'avi': MediaFormat.avi,
  };
  for (final fixture in videos.entries) {
    test(
      'routes real ${fixture.key} to video even with an audio extension',
      () async {
        final selection = SelectedFile(
          details: const FileDetails(name: 'track.mp3', mimeType: 'audio/mpeg'),
          access: LocalFileAccess('test/fixtures/media/video.${fixture.key}'),
        );
        final route = await routeFile(selection) as MediaRoute;
        expect(route.format, fixture.value);
        expect(route.format.video, isTrue);
      },
    );
  }

  // Made with ffmpeg from a test tone and a blue square.
  const more = {
    'tone.aac': MediaFormat.aac,
    'tone.wma': MediaFormat.wma,
    'tone.aiff': MediaFormat.aiff,
    'tone.wv': MediaFormat.wavPack,
    'tone.mka': MediaFormat.mka,
    'tone.m4b': MediaFormat.m4a,
    'video.3gp': MediaFormat.threeGp,
    'video.m4v': MediaFormat.mp4,
    'video.wmv': MediaFormat.wmv,
    'video.flv': MediaFormat.flv,
    'video.ts': MediaFormat.mpegTs,
    'video.m2ts': MediaFormat.mpegTs,
    'video.mpg': MediaFormat.mpegPs,
    'video.ogv': MediaFormat.ogv,
  };
  for (final fixture in more.entries) {
    test('routes ${fixture.key}', () async {
      final selection = SelectedFile(
        details: FileDetails(name: fixture.key),
        access: LocalFileAccess('test/fixtures/media/${fixture.key}'),
      );
      final route = await routeFile(selection);
      expect((route as MediaRoute).format, fixture.value);
    });
  }

  test('a TypeScript file is not a video, and words are not sound', () async {
    // "G" at the start and again where a second video packet would be.
    final source = 'G${' ' * 187}G'.codeUnits;
    expect(
      await routeFile(memorySelection('app.ts', source)),
      isA<MediaRoute>(),
    );
    expect(
      await routeFile(memorySelection('app.ts', 'const a = 1;\n'.codeUnits)),
      isA<TextRoute>(),
    );
    expect(await routeFile(memorySelection('a.txt', source)), isA<TextRoute>());
    for (final words in ['MAC address list\n', 'wvpk is a name\n']) {
      expect(
        await routeFile(memorySelection('a.txt', words.codeUnits)),
        isA<TextRoute>(),
        reason: words,
      );
    }
  });

  test('a damaged film says so', () async {
    for (final name in ['a.wmv', 'a.3gp', 'a.flv', 'a.aac']) {
      final route = await routeFile(memorySelection(name, [1, 2, 3]));
      expect((route as MetadataRoute).issue, FileIssue.invalidMedia);
    }
  });

  test('rejects an EBML file with an unknown document type', () async {
    final route = await routeFile(
      memorySelection('unknown.mkv', [0x1a, 0x45, 0xdf, 0xa3, 0x80]),
    );
    expect((route as MetadataRoute).issue, FileIssue.invalidMedia);
  });

  test('rejects a fake MP3 and does not route an external playlist', () async {
    final fake = await routeFile(
      memorySelection('sound.mp3', '%PDF'.codeUnits),
    );
    final playlist = await routeFile(
      memorySelection('music.m3u', 'https://example.com/audio.mp3'.codeUnits),
    );
    expect((fake as MetadataRoute).issue, FileIssue.invalidMedia);
    expect((playlist as MetadataRoute).issue, FileIssue.unsupported);
  });
}
