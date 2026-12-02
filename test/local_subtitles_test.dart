import 'package:flutter_test/flutter_test.dart';
import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/media/local_subtitles.dart';

import 'support/test_file_access.dart';

void main() {
  for (final extension in ['srt', 'vtt']) {
    test('accepts a real $extension text file', () async {
      final selected = SelectedFile(
        details: FileDetails(name: 'captions.$extension'),
        access: LocalFileAccess('test/fixtures/media/captions.$extension'),
      );
      expect(await readLocalSubtitle(selected), contains('caption'));
    });
  }

  test(
    'rejects misleading extensions, invalid Unicode and malformed cues',
    () async {
      for (final selected in [
        memorySelection('caps.txt', 'WEBVTT'.codeUnits),
        memorySelection('caps.srt', [0xff, 0xff]),
        memorySelection('caps.vtt', 'WEBVTT\n\n00:00.100 hello'.codeUnits),
      ]) {
        await expectLater(readLocalSubtitle(selected), throwsFormatException);
      }
    },
  );

  test('enforces the subtitle byte limit', () async {
    final selected = memorySelection(
      'caps.srt',
      List.filled(1024 * 1024 + 1, 0),
    );
    await expectLater(
      readLocalSubtitle(selected),
      throwsA(
        isA<FileReadException>().having(
          (failure) => failure.failure,
          'failure',
          FileReadFailure.tooLarge,
        ),
      ),
    );
  });
}
