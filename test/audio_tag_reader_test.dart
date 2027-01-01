import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:porta/features/audio/domain/tag_reader.dart';

Uint8List bytes(List<List<int>> parts) =>
    Uint8List.fromList([for (final part in parts) ...part]);

List<int> be32(int value) => [
  value >> 24 & 0xff,
  value >> 16 & 0xff,
  value >> 8 & 0xff,
  value & 0xff,
];

List<int> le32(int value) => be32(value).reversed.toList();

List<int> syncsafe(int value) => [
  value >> 21 & 0x7f,
  value >> 14 & 0x7f,
  value >> 7 & 0x7f,
  value & 0x7f,
];

List<int> id3Frame(String id, List<int> data, {required int major}) => [
  ...ascii.encode(id),
  ...(major == 4 ? syncsafe(data.length) : be32(data.length)),
  0,
  0,
  ...data,
];

List<int> text(String value, {int encoding = 3}) => [
  encoding,
  ...switch (encoding) {
    0 => latin1.encode(value),
    1 => [
      0xff,
      0xfe,
      for (final unit in value.codeUnits) ...[unit & 0xff, unit >> 8],
    ],
    _ => utf8.encode(value),
  },
];

Uint8List id3(List<List<int>> frames, {int major = 3, int flags = 0}) {
  final body = [for (final frame in frames) ...frame];
  return bytes([
    ascii.encode('ID3'),
    [major, 0, flags],
    syncsafe(body.length),
    body,
  ]);
}

final png = [0x89, 0x50, 0x4e, 0x47, 1, 2, 3, 4];

Future<ParsedAudio> parse(Uint8List data, {bool artwork = false}) =>
    readAudioTags(MemoryTagSource(data), artwork: artwork);

List<int> vorbisComments(Map<String, String> comments) {
  final entries = [
    for (final MapEntry(:key, :value) in comments.entries)
      utf8.encode('$key=$value'),
  ];
  return [
    ...le32(6),
    ...ascii.encode('vendor'),
    ...le32(entries.length),
    for (final entry in entries) ...[...le32(entry.length), ...entry],
  ];
}

List<int> oggPage(List<int> packet, int sequence) {
  // Lacing: 255 for each full segment, then the remainder (possibly 0).
  final table = <int>[];
  var left = packet.length;
  while (left >= 255) {
    table.add(255);
    left -= 255;
  }
  table.add(left);
  return [
    ...ascii.encode('OggS'),
    0,
    sequence == 0 ? 2 : 0,
    ...List.filled(8, 0),
    ...le32(1234),
    ...le32(sequence),
    ...le32(0),
    table.length,
    ...table,
    ...packet,
  ];
}

List<int> atom(String type, List<int> content) => [
  ...be32(content.length + 8),
  ...latin1.encode(type),
  ...content,
];

List<int> mp4Data(int kind, List<int> value) =>
    atom('data', [...be32(kind), ...be32(0), ...value]);

/// A SYLT frame body: [entries] of text and its time in milliseconds.
List<int> sylt(
  List<(String, int)> entries, {
  int encoding = 3,
  int timeFormat = 2,
  int content = 1,
}) {
  List<int> coded(String value) => encoding == 1
      ? [
          0xff,
          0xfe,
          for (final unit in value.codeUnits) ...[unit & 0xff, unit >> 8],
          0,
          0,
        ]
      : [...utf8.encode(value), 0];
  return [
    encoding,
    ...ascii.encode('eng'),
    timeFormat,
    content,
    ...coded(''),
    for (final (value, at) in entries) ...[...coded(value), ...be32(at)],
  ];
}

void main() {
  group('timed lyrics (SYLT)', () {
    Future<String?> lyrics(List<List<int>> frames) async =>
        (await parse(id3(frames))).tags.lyrics;
    List<int> timed(List<int> body) => id3Frame('SYLT', body, major: 3);
    List<int> plain(String words) => id3Frame('USLT', [
      3,
      ...ascii.encode('eng'),
      0,
      ...utf8.encode(words),
    ], major: 3);

    test('each entry is a line, in UTF-8 or UTF-16', () async {
      for (final encoding in [1, 3]) {
        expect(
          await lyrics([
            timed(
              sylt([('Héllo', 1000), ('World', 65432)], encoding: encoding),
            ),
          ]),
          '[00:01.00]Héllo\n[01:05.43]World',
          reason: 'encoding $encoding',
        );
      }
    });

    test('words and syllables are joined into their lines', () async {
      expect(
        await lyrics([
          timed(
            sylt([
              ('Hel', 1000),
              ('lo ', 1200),
              ('you', 1400),
              ('\nAnd ', 3000),
              ('me\n', 3200),
              ('too', 5000),
            ]),
          ),
        ]),
        '[00:01.00]Hello you\n[00:03.00]And me\n[00:05.00]too',
      );
    });

    test('beat plain lyrics, but not lyrics that carry times', () async {
      final frame = timed(sylt([('Timed', 1000)]));
      expect(await lyrics([plain('Only words'), frame]), '[00:01.00]Timed');
      expect(await lyrics([plain('[00:02.00]Own'), frame]), '[00:02.00]Own');
    });

    test('chords, frame counts and broken frames are not read', () async {
      expect(
        await lyrics([
          timed(sylt([('Am', 1000)], content: 5)),
        ]),
        isNull,
      );
      expect(
        await lyrics([
          timed(sylt([('Words', 40)], timeFormat: 1)),
        ]),
        isNull,
      );
      final whole = sylt([('One', 1000), ('Two', 2000)]);
      // Cut anywhere, it gives what is whole or nothing, and never throws.
      for (var length = 1; length < whole.length; length++) {
        await lyrics([timed(whole.sublist(0, length))]);
      }
      expect(
        await lyrics([timed(whole.sublist(0, whole.length - 2))]),
        '[00:01.00]One',
      );
    });
  });

  test('reads ID3v2.3 text, numbers, genre references and lyrics', () async {
    final parsed = await parse(
      id3([
        id3Frame('TIT2', text('Café', encoding: 1), major: 3),
        id3Frame('TPE1', text('Artist', encoding: 0), major: 3),
        id3Frame('TALB', text('Album'), major: 3),
        id3Frame('TPE2', text('Album Artist'), major: 3),
        id3Frame('TCON', text('(17)'), major: 3),
        id3Frame('TYER', text('1999'), major: 3),
        id3Frame('TRCK', text('4/12'), major: 3),
        id3Frame('TPOS', text('2/2'), major: 3),
        id3Frame('USLT', [
          3,
          ...ascii.encode('eng'),
          0,
          ...utf8.encode('La la'),
        ], major: 3),
        id3Frame('APIC', [
          0,
          ...ascii.encode('image/png'),
          0,
          3,
          0,
          ...png,
        ], major: 3),
      ]),
    );
    final tags = parsed.tags;
    expect(tags.title, 'Café');
    expect(tags.artist, 'Artist');
    expect(tags.album, 'Album');
    expect(tags.albumArtist, 'Album Artist');
    expect(tags.genre, 'Rock');
    expect(tags.year, 1999);
    expect(tags.track, 4);
    expect(tags.disc, 2);
    expect(tags.lyrics, 'La la');
    expect(tags.hasArtwork, isTrue);
    expect(parsed.artwork, isNull, reason: 'artwork is read only on request');
  });

  test('extracts the front cover on request', () async {
    final data = id3([
      id3Frame('APIC', [
        0,
        ...ascii.encode('image/png'),
        0,
        0,
        0,
        9,
        9,
      ], major: 3),
      id3Frame('APIC', [
        0,
        ...ascii.encode('image/png'),
        0,
        3,
        0,
        ...png,
      ], major: 3),
    ]);
    final parsed = await parse(data, artwork: true);
    expect(parsed.artwork, png);
  });

  test('reads ID3v2.4 multi-value frames and dates', () async {
    final parsed = await parse(
      id3([
        id3Frame('TPE1', [
          3,
          ...utf8.encode('A'),
          0,
          ...utf8.encode('B'),
        ], major: 4),
        id3Frame('TDRC', text('2021-05-01'), major: 4),
      ], major: 4),
    );
    expect(parsed.tags.artist, 'A; B');
    expect(parsed.tags.year, 2021);
  });

  test('reverses tag-wide unsynchronisation in ID3v2.3', () async {
    // 0xFF 0x00 in the stored frame becomes 0xFF after decoding.
    final frame = id3Frame('TIT2', [0, 0x41, 0xff, 0x42], major: 3);
    final stored = <int>[];
    for (final byte in frame) {
      stored.add(byte);
      if (byte == 0xff) stored.add(0);
    }
    final parsed = await parse(id3([stored], flags: 0x80));
    expect(parsed.tags.title, 'AÿB');
  });

  test('reads FLAC stream info, Vorbis comments and pictures', () async {
    final info = List.filled(34, 0);
    const rate = 44100;
    const samples = rate * 2;
    info[10] = rate >> 12;
    info[11] = rate >> 4 & 0xff;
    info[12] = (rate & 0xf) << 4;
    info.setRange(14, 18, be32(samples));
    final comments = vorbisComments({
      'TITLE': 'Flac title',
      'ARTIST': 'One',
      'artist': 'Two',
      'TRACKNUMBER': '7',
      'DATE': '2005',
    });
    final picture = [
      ...be32(3),
      ...be32(9),
      ...ascii.encode('image/png'),
      ...be32(0),
      ...List.filled(16, 0),
      ...be32(png.length),
      ...png,
    ];
    final data = bytes([
      ascii.encode('fLaC'),
      [0, 0, 0, 34],
      info,
      [4, 0, 0, comments.length],
      comments,
      [0x86, 0, picture.length >> 8, picture.length & 0xff],
      picture,
    ]);
    final parsed = await parse(data, artwork: true);
    expect(parsed.tags.title, 'Flac title');
    expect(parsed.tags.artist, 'One; Two');
    expect(parsed.tags.track, 7);
    expect(parsed.tags.year, 2005);
    expect(parsed.duration, const Duration(seconds: 2));
    expect(parsed.artwork, png);
  });

  test('reads Ogg Vorbis and Opus comment packets across pages', () async {
    final long = 'x' * 600;
    final vorbis = bytes([
      oggPage([1, ...ascii.encode('vorbis'), ...List.filled(20, 0)], 0),
      oggPage([
        3,
        ...ascii.encode('vorbis'),
        ...vorbisComments({'TITLE': long, 'GENRE': 'Jazz'}),
        1,
      ], 1),
    ]);
    final parsed = await parse(vorbis);
    expect(parsed.tags.title, long);
    expect(parsed.tags.genre, 'Jazz');

    final opus = bytes([
      oggPage([...ascii.encode('OpusHead'), ...List.filled(11, 0)], 0),
      oggPage([
        ...ascii.encode('OpusTags'),
        ...vorbisComments({'ALBUM': 'Opus album'}),
      ], 1),
    ]);
    expect((await parse(opus)).tags.album, 'Opus album');
  });

  test('reads MP4 item lists and movie duration', () async {
    final mvhd = atom('mvhd', [
      ...be32(0),
      ...be32(0),
      ...be32(0),
      ...be32(1000),
      ...be32(65000),
      ...List.filled(80, 0),
    ]);
    final ilst = atom('ilst', [
      ...atom('©nam', mp4Data(1, utf8.encode('M4A title'))),
      ...atom('©ART', mp4Data(1, utf8.encode('M4A artist'))),
      ...atom('trkn', mp4Data(0, [0, 0, 0, 3, 0, 10, 0, 0])),
      ...atom('gnre', mp4Data(0, [0, 18])),
      ...atom('covr', mp4Data(14, png)),
    ]);
    final meta = atom('meta', [
      ...be32(0),
      ...atom('hdlr', List.filled(25, 0)),
      ...ilst,
    ]);
    final data = bytes([
      atom('ftyp', ascii.encode('M4A mp42isom')),
      atom('moov', [...mvhd, ...atom('udta', meta)]),
      atom('mdat', List.filled(32, 0)),
    ]);
    final parsed = await parse(data, artwork: true);
    expect(parsed.tags.title, 'M4A title');
    expect(parsed.tags.artist, 'M4A artist');
    expect(parsed.tags.track, 3);
    expect(parsed.tags.genre, 'Rock');
    expect(parsed.duration, const Duration(seconds: 65));
    expect(parsed.artwork, png);
  });

  test('reads WAV INFO tags and duration without reading samples', () async {
    final info = [
      ...ascii.encode('INFO'),
      ...ascii.encode('INAM'),
      ...le32(5),
      ...ascii.encode('Tone'),
      0,
      0,
    ];
    final fmt = [
      ...le32(1 | 2 << 16),
      ...le32(8000),
      ...le32(32000),
      ...le32(4 | 16 << 16),
    ];
    final data = bytes([
      ascii.encode('RIFF'),
      le32(0),
      ascii.encode('WAVE'),
      ascii.encode('fmt '),
      le32(fmt.length),
      fmt,
      ascii.encode('LIST'),
      le32(info.length),
      info,
      ascii.encode('data'),
      le32(64000),
    ]);
    final parsed = await parse(data);
    expect(parsed.tags.title, 'Tone');
    expect(parsed.duration, const Duration(seconds: 2));
  });

  test(
    'malformed and hostile input yields empty tags instead of errors',
    () async {
      final cases = [
        Uint8List(0),
        Uint8List.fromList(ascii.encode('ID3')),
        // A frame that claims to be larger than the tag.
        id3([
          [...ascii.encode('TIT2'), ...be32(0x7fffffff), 0, 0, 3, 65],
        ]),
        // A FLAC block that points past the end of the file.
        bytes([
          ascii.encode('fLaC'),
          [4, 0xff, 0xff, 0xff],
          [1, 2, 3],
        ]),
        // A Vorbis comment count far larger than the data.
        bytes([
          ascii.encode('fLaC'),
          [0x84, 0, 0, 12],
          [...le32(0), ...le32(0x7fffffff), 1, 2, 3, 4],
        ]),
        // An MP4 atom with an impossible size.
        bytes([
          atom('ftyp', ascii.encode('M4A ')),
          be32(0xffffffff),
          ascii.encode('moov'),
        ]),
        Uint8List.fromList(List.generate(4096, (index) => index * 37 & 0xff)),
      ];
      for (final input in cases) {
        final parsed = await parse(input, artwork: true);
        expect(parsed.tags.title, isNull);
        expect(parsed.artwork, isNull);
      }
    },
  );

  test('real fixtures parse without errors', () async {
    for (final name in ['wav', 'mp3', 'flac', 'opus', 'm4a']) {
      final parsed = await withFileTagSource(
        'test/fixtures/media/tone.$name',
        (source) => readAudioTags(source, artwork: true),
      );
      if (name == 'wav' || name == 'flac' || name == 'm4a') {
        expect(parsed.duration, isNotNull, reason: name);
        expect(parsed.duration!.inMilliseconds, greaterThan(500), reason: name);
      }
    }
  });

  test('unreadable files report a read error', () async {
    await expectLater(
      withFileTagSource(
        '${Directory.systemTemp.path}/porta-missing-${DateTime.now().microsecondsSinceEpoch}.mp3',
        (source) => readAudioTags(source),
      ),
      throwsA(isA<FileSystemException>()),
    );
  });
}
