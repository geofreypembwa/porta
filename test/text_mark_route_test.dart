import 'package:flutter_test/flutter_test.dart';
import 'package:porta/features/files/file_router.dart';

import 'support/test_file_access.dart';

void main() {
  // FF FE, then "hi" in UTF-16 LE: also a plausible MP3 frame header.
  const marked = [0xff, 0xfe, 0x68, 0x00, 0x69, 0x00, 0x0a, 0x00];

  Future<FileRoute> route(String name) =>
      routeFile(memorySelection(name, marked));

  test('UTF-16 LE text and tables are not taken for music', () async {
    for (final name in ['notes.txt', 'data.json', 'main.dart']) {
      expect(await route(name), isA<TextRoute>(), reason: name);
    }
    for (final name in ['table.csv', 'table.tsv']) {
      expect(await route(name), isA<SpreadsheetRoute>(), reason: name);
    }
  });

  test('a file that does not call itself text is still sniffed', () async {
    expect(await route('track.mp3'), isA<MediaRoute>());
    expect(await route('unnamed'), isA<MediaRoute>());
  });
}
