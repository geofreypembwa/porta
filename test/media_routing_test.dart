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
