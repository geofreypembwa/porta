import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:porta/features/media/local_subtitles.dart';
import 'package:porta/features/video/data/video_store.dart';
import 'package:porta/features/video/domain/subtitle_files.dart';

import 'support/test_file_access.dart';

const _srt = '1\n00:00:01,000 --> 00:00:02,000\nCafé\n';

const _ass = r'''
[Script Info]
Title: x

[Events]
Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
Dialogue: 0,0:00:05.50,0:00:07.00,Default,,0,0,0,,{\b1}Second\Nline, with comma
Dialogue: 0,0:00:01.00,0:00:02.25,Default,,0,0,0,,First
Dialogue: 0,0:00:03.00,0:00:04.00,Default,,0,0,0,,{\p1}m 0 0 l 10 10
Comment: 0,0:00:08.00,0:00:09.00,Default,,0,0,0,,Hidden
''';

Future<String> _read(String name, List<int> bytes) =>
    readLocalSubtitle(memorySelection(name, bytes));

void main() {
  test('reads UTF-8, UTF-16 and Latin-1', () async {
    final utf16 = [
      0xff,
      0xfe,
      for (final unit in _srt.codeUnits) ...[unit & 0xff, unit >> 8],
    ];
    for (final bytes in [utf8.encode(_srt), latin1.encode(_srt), utf16]) {
      expect(await _read('a.srt', bytes), _srt);
    }
  });

  test('shows ASS as plain text in time order', () async {
    final read = await _read('a.ass', utf8.encode(_ass));
    expect(
      read,
      '1\n00:00:01,000 --> 00:00:02,250\nFirst\n\n'
      '2\n00:00:05,500 --> 00:00:07,000\nSecond\nline, with comma\n',
    );
  });

  test('refuses binary data and files with no cues', () async {
    for (final (name, bytes) in [
      ('a.srt', Uint8List.fromList([0, 1, 2, 3])),
      ('a.srt', utf8.encode('just words')),
      ('a.ass', utf8.encode('[Events]\n')),
      ('a.sub', utf8.encode(_srt)),
    ]) {
      await expectLater(_read(name, bytes), throwsFormatException);
    }
  });

  test('ASS and SSA files beside a video are matched', () {
    expect(
      matchSubtitles('Film.mkv', [
        'Film.ass',
        'Film.sw.ssa',
        'Film.txt',
      ]).map((match) => match.name),
      ['Film.ass', 'Film.sw.ssa'],
    );
  });

  test('a saved style is kept, replaced, forgotten and limited', () async {
    final store = VideoStore();
    const mine = SubtitleStyle(font: 'serif', bold: true, bottom: 400);
    await store.saveSubtitleStyle('Mine', mine);
    expect(store.settings.ownSubtitleStyles, {'Mine': mine});
    await store.saveSubtitleStyle('Mine', null);
    expect(store.settings.ownSubtitleStyles, isEmpty);
    for (var i = 0; i <= VideoSettings.maxOwnStyles; i++) {
      await store.saveSubtitleStyle('$i', mine);
    }
    expect(store.settings.ownSubtitleStyles.keys.first, '1');
    expect(
      SubtitleStyle.decode({'font': 'Comic', 'bold': 'yes'}),
      const SubtitleStyle(),
    );
  });
}
