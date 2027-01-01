import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart' show getCrc32;
import 'package:flutter_test/flutter_test.dart';
import 'package:koni_reading/sevenz.dart';
import 'package:porta/features/archives/archive_reader.dart';

// The fixtures were made by 7-Zip itself; see each test for the options.
const _fixtures = 'test/fixtures/archives/sevenz';

late Directory _work;

List<int> _hello() => utf8.encode('Hello from inside 7z.\n' * 40);

List<int> _code() => [
  for (var i = 0; i < 3000; i++) ...[
    0x55,
    0x89,
    0xe5,
    0xe8,
    ...(ByteData(
      4,
    )..setUint32(0, (i * 97) % 5000, Endian.little)).buffer.asUint8List(),
    0x5d,
    0xc3,
  ],
];

ArchiveListing _list(String path) => listArchive(
  path,
  ArchiveKind.sevenZip,
  workspace: _work.path,
  name: 'a.7z',
);

List<int> _take(ArchiveListing listing, String path) {
  final item = listing.items.firstWhere((item) => item.parts.join('/') == path);
  final target = '${_work.path}/out';
  extractEntry(listing, item, target);
  return File(target).readAsBytesSync();
}

Matcher _problem(ArchiveProblem problem) => throwsA(
  isA<ArchiveProblemException>().having((e) => e.problem, 'problem', problem),
);

/// A 7z number in its longest form.
List<int> _number(int value) => [
  0xff,
  ...(ByteData(8)..setUint64(0, value, Endian.little)).buffer.asUint8List(),
];

List<int> _le(int value, int bytes) => [
  for (var i = 0; i < bytes; i++) (value >> (8 * i)) & 0xff,
];

/// A 7z file around a hand-made [header], with true checksums.
String _made(List<int> header, {List<int> packed = const []}) {
  final start = [
    ..._le(packed.length, 8),
    ..._le(header.length, 8),
    ..._le(getCrc32(header), 4),
  ];
  final path = '${_work.path}/made.7z';
  File(path).writeAsBytesSync([
    ...[0x37, 0x7a, 0xbc, 0xaf, 0x27, 0x1c, 0, 4],
    ..._le(getCrc32(start), 4),
    ...start,
    ...packed,
    ...header,
  ]);
  return path;
}

/// A header with one block of one coder, unpacking to [size] bytes, and one
/// file of that size.
List<int> _oneBlock({
  required List<int> coder,
  required int packed,
  required int size,
}) => [
  0x01, 0x04, //
  0x06, 0x00, 0x01, 0x09, ..._number(packed), 0x00,
  0x07, 0x0b, 0x01, 0x00, 0x01, ...coder,
  0x0c, ..._number(size), 0x00,
  0x00,
  0x05, 0x01, 0x11, 0x05, 0x00, 0x61, 0x00, 0x00, 0x00, 0x00,
  0x00,
];

/// Why the reader itself refuses the file at [path] or its first file.
String _refusal(String path) {
  final file = File(path).openSync();
  try {
    final archive = SevenZArchive.open(file);
    archive.read(archive.entries.first);
    return 'read';
  } on UnreadableException catch (error) {
    return error.detail;
  } finally {
    file.closeSync();
  }
}

const _copy = [0x01, 0x00];
const _lzma2 = [0x21, 0x21, 0x01, 0x00];

void main() {
  setUp(() => _work = Directory.systemTemp.createTempSync('porta-7z-'));
  tearDown(() => _work.deleteSync(recursive: true));

  test('7z is known by how it begins', () {
    final prefix = File('$_fixtures/lzma2.7z').readAsBytesSync();
    expect(detectArchive(prefix, null), ArchiveKind.sevenZip);
  });

  for (final name in [
    'lzma2', // solid, as 7-Zip writes by default
    'lzma',
    'copy',
    'deflate',
    'delta',
    'bcj',
    'each', // not solid, table of contents not compressed
  ]) {
    test('lists and opens what 7-Zip packed: $name', () {
      final listing = _list('$_fixtures/$name.7z');
      expect(
        listing.items.map((item) => item.parts.join('/')),
        containsAll([
          'hello.txt',
          'empty.txt',
          'sub/naïve name.txt',
          'sub/code.bin',
        ]),
      );
      expect(
        listing.items.where((item) => item.folder).map((item) => item.name),
        ['sub'],
      );
      expect(listing.items.every((item) => item.blocked == null), isTrue);
      expect(_take(listing, 'hello.txt'), _hello());
      expect(_take(listing, 'sub/code.bin'), _code());
      expect(
        utf8.decode(_take(listing, 'sub/naïve name.txt')),
        'Second file.\n',
      );
      expect(_take(listing, 'empty.txt'), isEmpty);
    });
  }

  test('what PORTA cannot unpack is still listed, and says why', () {
    for (final (name, why) in [
      ('bcj2', ArchiveProblem.unsupported),
      ('ppmd', ArchiveProblem.unsupported),
      ('locked', ArchiveProblem.encrypted),
    ]) {
      final listing = _list('$_fixtures/$name.7z');
      final item = listing.items.firstWhere((item) => item.name == 'code.bin');
      expect(item.blocked, why, reason: name);
      expect(() => _take(listing, 'sub/code.bin'), _problem(why));
    }
    // With the names encrypted too there is nothing to list.
    expect(
      () => _list('$_fixtures/hidden.7z'),
      _problem(ArchiveProblem.encrypted),
    );
    final links = _list('$_fixtures/link.7z');
    expect(
      {for (final item in links.items) item.name: item.blocked},
      {'real.txt': null, 'link.txt': ArchiveProblem.unsupported},
    );
  });

  test('only as many entries as the limit are listed', () {
    final listing = listArchive(
      '$_fixtures/lzma2.7z',
      ArchiveKind.sevenZip,
      workspace: _work.path,
      name: 'a.7z',
      limits: const ArchiveLimits(entries: 2),
    );
    expect(listing.items, hasLength(2));
    expect(listing.cut, isTrue);
  });

  group('a made-up header cannot ask for memory or time', () {
    test('sixty million files in one block', () {
      final path = _made([
        0x01, 0x04, 0x07, 0x0b, 0x01, 0x00, 0x01, ..._copy, //
        0x0c, 0x00, 0x00,
        0x08, 0x0d, ..._number(60000000), 0x0a, 0x01, 0x00,
        0x00, 0x00,
      ]);
      expect(() => _list(path), _problem(ArchiveProblem.tooLarge));
    });

    test('more blocks of files than the limit between them', () {
      final path = _made([
        0x01, 0x04, 0x07, 0x0b, 0x02, 0x00, //
        0x01, ..._copy, 0x01, ..._copy,
        0x0c, 0x00, 0x00, 0x00,
        0x08, 0x0d, ..._number(90000), ..._number(90000), 0x0a, 0x01, 0x00,
        0x00, 0x00,
      ]);
      expect(() => _list(path), _problem(ArchiveProblem.tooLarge));
    });

    test('a coder with very many streams', () {
      final path = _made([
        0x01, 0x04, 0x07, 0x0b, 0x01, 0x00, //
        0x01, 0x11, 0x00, ..._number(150000), ..._number(150000),
        ...List.filled(300000, 0),
        0x00, 0x00,
      ]);
      expect(() => _list(path), _problem(ArchiveProblem.unsupported));
    });

    test('a property repeated for a hundred thousand files', () {
      final path = _made([
        0x01, 0x05, ..._number(100000), //
        for (var i = 0; i < 200000; i++) ...[0x0e, 0x00],
        0x00, 0x00,
      ]);
      final watch = Stopwatch()..start();
      expect(() => _list(path), _problem(ArchiveProblem.damaged));
      expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
    });

    test('sixty million names', () {
      final path = _made([
        0x01, 0x05, ..._number(60000000), //
        0x0e, 0x01, 0x00, 0x00, 0x00,
      ]);
      expect(() => _list(path), _problem(ArchiveProblem.tooLarge));
    });

    test('the same property twice', () {
      final path = _made([
        0x01, 0x05, 0x01, //
        0x0e, 0x01, 0x80, 0x0e, 0x01, 0x80, 0x00, 0x00,
      ]);
      expect(_refusal(path), contains('repeated'));
    });

    test('a property that reads past what it says it holds', () {
      // A time needs ten bytes; this one claims two.
      final path = _made([
        0x01, 0x05, 0x01, 0x0e, 0x01, 0x80, //
        0x14, 0x02, 0x01, 0x00,
        0x19, 0x08, 0, 0, 0, 0, 0, 0, 0, 0,
        0x00, 0x00,
      ]);
      expect(_refusal(path), contains('too short'));
    });

    test('a block far larger than its bytes', () {
      final path = _made(
        _oneBlock(coder: _lzma2, packed: 6, size: 200 * 1024 * 1024),
        packed: [0x01, 0x00, 0x00, 0x41, 0x00, 0x00],
      );
      // Refused before two hundred megabytes are set aside for it.
      expect(_refusal(path), contains('larger than its bytes'));
      // One over the limit is refused before that.
      final over = _made(
        _oneBlock(coder: _copy, packed: 1, size: 300 * 1024 * 1024),
        packed: [0],
      );
      expect(_list(over).items.single.blocked, ArchiveProblem.tooLarge);
    });

    test('a small file is read back from a made header', () {
      // Shows that the hand-made headers above are read as meant.
      final path = _made(
        _oneBlock(coder: _lzma2, packed: 5, size: 1),
        packed: [0x01, 0x00, 0x00, 0x41, 0x00],
      );
      expect(_take(_list(path), 'a'), [0x41]);
    });

    test('an LZMA2 chunk with tables larger than LZMA2 allows', () {
      // lc 8 and lp 4: every such chunk would clear six megabytes.
      final path = _made(
        _oneBlock(coder: _lzma2, packed: 11, size: 1),
        packed: [0xe0, 0, 0, 0, 4, 4 * 9 + 8, 0, 0, 0, 0, 0],
      );
      expect(_refusal(path), contains('invalid LZMA2 properties'));
    });
  });

  test('cut and altered files end in a message, never in anything else', () {
    final random = Random(7);
    final watch = Stopwatch()..start();
    var refused = 0;
    for (final name in ['lzma2', 'lzma', 'deflate', 'bcj', 'each']) {
      final good = File('$_fixtures/$name.7z').readAsBytesSync();
      final view = ByteData.sublistView(good);
      final headerAt = 32 + view.getUint64(12, Endian.little);
      for (var round = 0; round < 300; round++) {
        var bytes = Uint8List.fromList(good);
        if (round % 10 == 0) {
          bytes = bytes.sublist(0, random.nextInt(bytes.length));
        } else {
          // Alter the table of contents or the packed data, and then mend the
          // checksums, so that the parser itself meets the change.
          final inHeader = round.isEven;
          for (var i = 0; i <= random.nextInt(3); i++) {
            final at = inHeader
                ? headerAt + random.nextInt(bytes.length - headerAt)
                : 32 + random.nextInt(headerAt - 32);
            bytes[at] = random.nextInt(256);
          }
          final data = ByteData.sublistView(bytes);
          data.setUint32(
            28,
            getCrc32(Uint8List.sublistView(bytes, headerAt)),
            Endian.little,
          );
          data.setUint32(
            8,
            getCrc32(Uint8List.sublistView(bytes, 12, 32)),
            Endian.little,
          );
        }
        final path = '${_work.path}/bad.7z';
        File(path).writeAsBytesSync(bytes);
        try {
          final listing = _list(path);
          for (final item in listing.items) {
            if (item.folder || item.blocked != null) continue;
            extractEntry(listing, item, '${_work.path}/out');
          }
        } on ArchiveProblemException {
          refused++;
        }
      }
    }
    expect(refused, greaterThan(500));
    expect(watch.elapsed, lessThan(const Duration(seconds: 60)));
  });

  group('the time limit', () {
    test('stops work that does not end', () async {
      await expectLater(
        runWithin(_forever, const Duration(milliseconds: 300)),
        _problem(ArchiveProblem.slow),
      );
    });

    test('passes on a result and a problem', () async {
      const limit = Duration(seconds: 20);
      expect(await runWithin(_seven, limit), 7);
      await expectLater(
        runWithin(_refuse, limit),
        _problem(ArchiveProblem.encrypted),
      );
    });
  });
}

// Top level, so that they can be sent to another isolate.
int _forever() {
  var i = 0;
  while (i >= 0) {
    i = (i + 1) & 0xffff;
  }
  return i;
}

int _seven() => 7;

int _refuse() => throw const ArchiveProblemException(ArchiveProblem.encrypted);
