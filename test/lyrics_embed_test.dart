import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:porta/features/audio/data/lyrics_embed.dart';
import 'package:porta/features/audio/domain/tag_reader.dart';

List<int> be32(int v) => [v >> 24 & 255, v >> 16 & 255, v >> 8 & 255, v & 255];
List<int> le32(int v) => be32(v).reversed.toList();
List<int> syncsafe(int v) => [
  v >> 21 & 127,
  v >> 14 & 127,
  v >> 7 & 127,
  v & 127,
];

/// MPEG audio: frame headers with arbitrary bytes between them.
final audio = [
  for (var i = 0; i < 2000; i++) ...[
    0xff,
    0xfb,
    0x90,
    0x00,
    i & 255,
    0,
    0xff,
    0,
  ],
];

List<int> frame(String id, List<int> data, {int major = 3}) => [
  ...ascii.encode(id),
  ...(major == 4 ? syncsafe(data.length) : be32(data.length)),
  0,
  0,
  ...data,
];

List<int> words(String value) => [3, ...utf8.encode(value)];

List<int> id3(
  List<List<int>> frames, {
  int major = 3,
  int flags = 0,
  List<int> after = const [0, 0, 0, 0],
}) {
  final body = [for (final f in frames) ...f, ...after];
  return [
    ...ascii.encode('ID3'),
    major,
    0,
    flags,
    ...syncsafe(body.length),
    ...body,
  ];
}

List<int> block(int type, List<int> data, {bool last = false}) => [
  (last ? 128 : 0) | type,
  data.length >> 16 & 255,
  data.length >> 8 & 255,
  data.length & 255,
  ...data,
];

List<int> comments(List<String> entries) => [
  ...le32(6),
  ...ascii.encode('vendor'),
  ...le32(entries.length),
  for (final e in entries) ...[
    ...le32(utf8.encode(e).length),
    ...utf8.encode(e),
  ],
];

/// A STREAMINFO for a second of 44.1 kHz, and frames after the metadata.
final streamInfo = [
  16,
  0,
  16,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0x0a,
  0xc4,
  0x42,
  0xf0,
  0,
  0,
  0xac,
  0x44,
  ...List.filled(16, 7),
];
final frames = [0xff, 0xf8, for (var i = 0; i < 4000; i++) i * 7 & 255];

List<int> flac(List<List<int>> blocks) => [
  ...ascii.encode('fLaC'),
  ...block(0, streamInfo, last: blocks.isEmpty),
  for (var i = 0; i < blocks.length; i++) ...[
    blocks[i][0] | (i == blocks.length - 1 ? 128 : 0),
    ...blocks[i].skip(1),
  ],
  ...frames,
];

bool endsWith(List<int> whole, List<int> tail) {
  if (whole.length < tail.length) return false;
  final from = whole.length - tail.length;
  for (var i = 0; i < tail.length; i++) {
    if (whole[from + i] != tail[i]) return false;
  }
  return true;
}

bool contains(List<int> whole, List<int> part) =>
    latin1.decode(whole).contains(latin1.decode(part));

const lyrics = '[00:01.00]Héllo — ÿou\n[00:02.50]दिल से';

void main() {
  late Directory folder;

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('porta.embed');
  });
  tearDown(() => folder.delete(recursive: true));

  File song(String name, List<int> bytes) =>
      File('${folder.path}/$name')..writeAsBytesSync(bytes);

  Future<ParsedAudio> tags(File file) =>
      readAudioTags(MemoryTagSource(file.readAsBytesSync()), artwork: true);

  /// Only the song is in the folder: no copy was left behind.
  void expectAlone(File file) =>
      expect(folder.listSync().map((e) => e.path), [file.path]);

  for (final major in [3, 4]) {
    test('MP3 with a 2.$major tag: lyrics in, everything else kept', () async {
      final title = frame('TIT2', words('Song'), major: major);
      final private = frame('PRIV', [1, 2, 3, 0, 255], major: major);
      final picture = frame('APIC', [
        0,
        ...ascii.encode('image/png'),
        0,
        3,
        0,
        9,
        8,
        7,
      ], major: major);
      final old = frame('USLT', [3, 101, 110, 103, 0, 65], major: major);
      final file = song('a.mp3', [
        ...id3([title, private, old, picture], major: major),
        ...audio,
      ]);

      expect(await embedLyrics(file.path, lyrics), EmbedResult.written);

      final now = file.readAsBytesSync();
      expect(now[3], major);
      expect(endsWith(now, audio), isTrue);
      expect(contains(now, private), isTrue);
      expect(contains(now, picture), isTrue);
      expect(contains(now, old), isFalse);
      final read = await tags(file);
      expect(read.tags.title, 'Song');
      expect(read.tags.lyrics, lyrics);
      expect(read.artwork, [9, 8, 7]);
      expectAlone(file);

      // Writing again replaces, and does not pile up.
      expect(await embedLyrics(file.path, 'Second'), EmbedResult.written);
      expect((await tags(file)).tags.lyrics, 'Second');
      expect(
        'USLT'.allMatches(latin1.decode(file.readAsBytesSync())),
        hasLength(1),
      );
    });
  }

  test('MP3: old timed words go, chords and the rest stay', () async {
    List<int> sylt(int content, String value) => frame('SYLT', [
      3,
      101,
      110,
      103,
      2,
      content,
      0,
      ...utf8.encode(value),
      0,
      0,
      0,
      3,
      232,
    ]);
    final chords = sylt(5, 'Am');
    final file = song('a.mp3', [
      ...id3([sylt(1, 'Old timed words'), chords]),
      ...audio,
    ]);
    expect(
      await embedLyrics(file.path, 'New plain words'),
      EmbedResult.written,
    );
    final now = file.readAsBytesSync();
    expect(contains(now, utf8.encode('Old timed words')), isFalse);
    expect(contains(now, chords), isTrue);
    expect((await tags(file)).tags.lyrics, 'New plain words');
  });

  test('MP3 without a tag gets one, with the old tag’s words', () async {
    List<int> field(String value, int length) => [
      ...latin1.encode(value),
      ...List.filled(length - value.length, 0),
    ];
    final v1 = [
      ...ascii.encode('TAG'),
      ...field('Old title', 30),
      ...field('Old artist', 30),
      ...field('Old album', 30),
      ...field('1999', 4),
      ...field('', 28),
      0,
      7,
      12,
    ];
    final file = song('a.mp3', [...audio, ...v1]);
    expect(await embedLyrics(file.path, lyrics), EmbedResult.written);
    expect(endsWith(file.readAsBytesSync(), [...audio, ...v1]), isTrue);
    final read = (await tags(file)).tags;
    expect(read.title, 'Old title');
    expect(read.artist, 'Old artist');
    expect(read.album, 'Old album');
    expect(read.track, 7);
    expect(read.lyrics, lyrics);
  });

  test('FLAC: lyrics in the comments, everything else kept', () async {
    final application = block(2, [1, 2, 3, 4, 5]);
    final file = song(
      'a.flac',
      flac([
        application,
        block(
          4,
          comments([
            'TITLE=Song',
            'ARTIST=Ada',
            'MOOD=calm',
            'lyrics=old words',
            'UNSYNCEDLYRICS=older words',
          ]),
        ),
        block(1, List.filled(100, 0)),
      ]),
    );

    expect(await embedLyrics(file.path, lyrics), EmbedResult.written);

    final now = file.readAsBytesSync();
    expect(endsWith(now, frames), isTrue);
    expect(contains(now, streamInfo), isTrue);
    expect(contains(now, application.skip(1).toList()), isTrue);
    expect(contains(now, utf8.encode('MOOD=calm')), isTrue);
    expect(contains(now, utf8.encode('old words')), isFalse);
    expect(contains(now, utf8.encode('older words')), isFalse);
    final read = (await tags(file)).tags;
    expect(read.title, 'Song');
    expect(read.artist, 'Ada');
    expect(read.lyrics, lyrics);
    expectAlone(file);
  });

  test('FLAC without comments gets them', () async {
    final file = song('a.flac', flac([]));
    expect(await embedLyrics(file.path, lyrics), EmbedResult.written);
    expect((await tags(file)).tags.lyrics, lyrics);
    expect(endsWith(file.readAsBytesSync(), frames), isTrue);
  });

  test('a file that cannot be rewritten safely is left alone', () async {
    final title = frame('TIT2', words('Song'));
    final hostile = <String, List<int>>{
      'unsync.mp3': [
        ...id3([title], flags: 0x80),
        ...audio,
      ],
      'extended.mp3': [
        ...id3([title], flags: 0x40),
        ...audio,
      ],
      'v22.mp3': [...id3([], major: 2), ...audio],
      // Bytes after the frames that are not padding would be lost.
      'junk.mp3': [
        ...id3([title], after: [0, 0, 5, 0]),
        ...audio,
      ],
      'badid.mp3': [
        ...id3([title], after: ascii.encode('ab~!123456')),
        ...audio,
      ],
      'longframe.mp3': [
        ...id3([
          [...ascii.encode('TIT2'), ...be32(0x7fffffff), 0, 0, 1],
        ]),
        ...audio,
      ],
      'huge.mp3': [
        ...ascii.encode('ID3'),
        3,
        0,
        0,
        127,
        127,
        127,
        127,
        ...audio,
      ],
      'notaudio.mp3': utf8.encode('just some words, ' * 100),
      'wave.mp3': [...ascii.encode('RIFF'), ...List.filled(40, 0), ...audio],
      'flacinside.mp3': [
        ...id3([title]),
        ...flac([]),
      ],
      'short.mp3': [1, 2, 3],
      'mp3inside.flac': [...audio],
      'truncated.flac': flac([]).sublist(0, 20),
      'longblock.flac': [
        ...ascii.encode('fLaC'),
        ...block(0, streamInfo),
        0x84,
        255,
        255,
        255,
        ...frames,
      ],
      'badcomments.flac': flac([
        block(4, [...le32(6), ...ascii.encode('vendor'), ...le32(5)]),
      ]),
      'twocomments.flac': flac([
        block(4, comments(['TITLE=a'])),
        block(4, comments(['TITLE=b'])),
      ]),
      'noframes.flac': [...flac([]).sublist(0, 42), ...utf8.encode('words')],
      'song.ogg': [...audio],
    };
    for (final MapEntry(key: name, value: bytes) in hostile.entries) {
      final file = song(name, bytes);
      expect(
        await embedLyrics(file.path, lyrics),
        EmbedResult.unsupported,
        reason: name,
      );
      expect(file.readAsBytesSync(), bytes, reason: name);
      expectAlone(file);
      file.deleteSync();
    }
  });

  test('a link is left alone, and so is what it points at', () async {
    final real = song('real.mp3', audio);
    Link('${folder.path}/link.mp3').createSync(real.path);
    expect(
      await embedLyrics('${folder.path}/link.mp3', lyrics),
      EmbedResult.unsupported,
    );
    expect(real.readAsBytesSync(), audio);
  });

  test('text too long to read back is refused', () async {
    final file = song('a.mp3', audio);
    expect(
      await embedLyrics(file.path, 'a' * (maxEmbedChars + 1)),
      EmbedResult.tooLong,
    );
    expect(await embedLyrics(file.path, '  '), EmbedResult.unsupported);
    expect(file.readAsBytesSync(), audio);
    expect(
      await embedLyrics(file.path, 'a' * maxEmbedChars),
      EmbedResult.written,
    );
  });

  group('the original stays when', () {
    final original = [
      ...id3([frame('TIT2', words('Song'))]),
      ...audio,
    ];

    Future<void> breaking(
      Future<void> Function(File copy, File file) how,
    ) async {
      final file = song('a.mp3', original);
      final result = await embedLyrics(
        file.path,
        lyrics,
        tamper: (copy) => how(copy, file),
      );
      expect(result, EmbedResult.failed);
      expectAlone(file);
    }

    Future<void> flip(File copy, int Function(Uint8List bytes) at) async {
      final bytes = copy.readAsBytesSync();
      bytes[at(bytes)] ^= 1;
      copy.writeAsBytesSync(bytes);
    }

    test('one byte of the audio differs in the copy', () async {
      await breaking((copy, file) => flip(copy, (b) => b.length - 3));
      expect(File('${folder.path}/a.mp3').readAsBytesSync(), original);
    });

    test('the copy is cut short', () async {
      await breaking((copy, file) async {
        final bytes = copy.readAsBytesSync();
        copy.writeAsBytesSync(bytes.sublist(0, bytes.length - 100));
      });
      expect(File('${folder.path}/a.mp3').readAsBytesSync(), original);
    });

    test('the copy’s tag differs from what was built', () async {
      // The first letter of the title, which still parses.
      await breaking((copy, file) => flip(copy, (b) => 21));
      expect(File('${folder.path}/a.mp3').readAsBytesSync(), original);
    });

    test('writing stops half way', () async {
      await breaking((copy, file) async {
        throw const FileSystemException('disk full');
      });
      expect(File('${folder.path}/a.mp3').readAsBytesSync(), original);
    });

    test('the song’s audio is changed by something else meanwhile', () async {
      await breaking((copy, file) async {
        file.writeAsBytesSync([...original, 1]);
      });
      expect(File('${folder.path}/a.mp3').readAsBytesSync(), [...original, 1]);
    });

    test('its details are changed meanwhile, at the same size', () async {
      // The same length, and the audio untouched.
      final retitled = [...original]..[21] ^= 1;
      await breaking((copy, file) async {
        file.writeAsBytesSync(retitled);
      });
      expect(File('${folder.path}/a.mp3').readAsBytesSync(), retitled);
    });
  });

  test('permissions are kept', () async {
    if (Platform.isWindows) return;
    final file = song('a.mp3', audio);
    await Process.run('chmod', ['600', file.path]);
    expect(await embedLyrics(file.path, lyrics), EmbedResult.written);
    expect(file.statSync().mode & 511, 384);
  });
}
