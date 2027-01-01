import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart' show getCrc32;
import 'package:flutter_test/flutter_test.dart';
import 'package:koni_reading/rar.dart';
import 'package:koni_reading/src/rar4_filters.dart';
import 'package:porta/features/archives/archive_reader.dart';

// The .rar fixtures are the test files of koni_rar 0.9.0 (MIT), made with RAR
// itself; every stored checksum is tested when a file is read.
const _fixtures = 'test/fixtures/archives/rar';

late Directory _work;

ArchiveListing _list(String path, {ArchiveLimits? limits}) => listArchive(
  path,
  ArchiveKind.rar,
  workspace: _work.path,
  name: 'a.rar',
  limits: limits ?? const ArchiveLimits(),
);

/// Every file that can be opened, and what it holds.
Map<String, List<int>> _open(ArchiveListing listing) => {
  for (final item in listing.items)
    if (!item.folder && item.blocked == null)
      item.parts.join('/'): () {
        final target = '${_work.path}/out';
        extractEntry(listing, item, target);
        return File(target).readAsBytesSync();
      }(),
};

Matcher _problem(ArchiveProblem problem) => throwsA(
  isA<ArchiveProblemException>().having((e) => e.problem, 'problem', problem),
);

/// Why the reader itself refuses the first file at [path].
String _refusal(String path) {
  final file = File(path).openSync();
  try {
    final archive = RarArchive.open(file);
    archive.read(archive.entries.first);
    return 'read';
  } on UnreadableException catch (error) {
    return error.detail;
  } finally {
    file.closeSync();
  }
}

/// Bits, the highest first, as RAR writes them.
class _Bits {
  final bytes = <int>[];
  var length = 0;

  void put(int value, int count) {
    for (var i = count - 1; i >= 0; i--) {
      if (length % 8 == 0) bytes.add(0);
      bytes.last |= ((value >> i) & 1) << (7 - length % 8);
      length++;
    }
  }
}

/// One compressed RAR5 block whose only symbols are the letter A (bit 0) and
/// "a filter follows" (bit 1). [filters] are (start, length) pairs, [letters]
/// how many As are written out; [claim] overrides the block's own size.
List<int> _block({
  List<(int, int)> filters = const [],
  int letters = 0,
  int? claim,
}) {
  final bits = _Bits();
  // The code of the code lengths: "1" and "a long run of zeros".
  for (var symbol = 0; symbol < 20; symbol++) {
    bits.put(symbol == 1 || symbol == 19 ? 1 : 0, 4);
  }
  void zeros(int count) => bits
    ..put(1, 1)
    ..put(count - 11, 7);
  zeros(65);
  bits.put(0, 1); // A has a code of one bit
  zeros(138);
  zeros(52);
  bits.put(0, 1); // and so has the filter symbol, 256
  zeros(138);
  zeros(35);
  for (final (start, length) in filters) {
    bits.put(1, 1);
    for (final value in [start, length]) {
      bits
        ..put(0, 2)
        ..put(value, 8);
    }
    bits.put(1, 3); // the x86 filter
  }
  for (var i = 0; i < letters; i++) {
    bits.put(0, 1);
  }
  final size = claim ?? bits.bytes.length;
  final last = claim != null || bits.length % 8 == 0 ? 8 : bits.length % 8;
  final flags = 0x80 | 0x40 | (1 << 3) | (last - 1);
  return [
    flags,
    0x5a ^ flags ^ (size & 0xff) ^ (size >> 8),
    size & 0xff,
    size >> 8,
    ...bits.bytes,
  ];
}

List<int> _varint(int value) {
  final bytes = <int>[];
  var rest = value;
  while (rest >= 128) {
    bytes.add(rest & 0x7f | 0x80);
    rest >>= 7;
  }
  return bytes..add(rest);
}

List<int> _le32(int value) => [
  for (var i = 0; i < 4; i++) (value >> (8 * i)) & 0xff,
];

/// A RAR5 file header and its data.
List<int> _file(
  List<int> data, {
  required int size,
  required List<int> content,
  int method = 3,
  bool solid = false,
  bool encrypted = false,
}) {
  final extra = encrypted ? [1, 1] : <int>[];
  final body = [
    2,
    encrypted ? 3 : 2,
    if (encrypted) extra.length,
    ..._varint(data.length),
    4, // a checksum follows
    ..._varint(size),
    0,
    ..._le32(getCrc32(content)),
    ..._varint(method << 7 | (solid ? 0x40 : 0)),
    0,
    1, 0x61,
    ...extra,
  ];
  return [0, 0, 0, 0, ..._varint(body.length), ...body, ...data];
}

String _made(List<List<int>> files) {
  final path = '${_work.path}/made.rar';
  File(path).writeAsBytesSync([
    ...[0x52, 0x61, 0x72, 0x21, 0x1a, 0x07, 0x01, 0x00],
    for (final file in files) ...file,
  ]);
  return path;
}

/// A record of the standard delta filter over [length] bytes: the first one
/// brings its program, later ones name it.
Uint8List _delta(int length, {bool first = false}) {
  const program = [
    47, 1, 154, 65, 128, 236, 39, 72, 47, 9, 118, 109, 211, 234, 65, 91, //
    89, 68, 232, 23, 92, 225, 108, 145, 76, 78, 63, 119, 0,
  ];
  final bits = _Bits();
  void number(int value) => bits
    ..put(3, 2)
    ..put(value, 32);
  number(first ? 0 : 1);
  number(0); // where
  number(length);
  bits.put(1, 7); // register 0 is set
  number(1); // one channel
  if (first) {
    number(program.length);
    for (final byte in program) {
      bits.put(byte, 8);
    }
  }
  return Uint8List.fromList(bits.bytes);
}

const _flags = 0x80 | 0x20 | 0x10;

void main() {
  setUp(() => _work = Directory.systemTemp.createTempSync('porta-rar-'));
  tearDown(() => _work.deleteSync(recursive: true));

  test('RAR is known by how it begins', () {
    for (final name in ['normal.rar', 'solid_rar4.rar']) {
      final prefix = File('$_fixtures/$name').readAsBytesSync();
      expect(detectArchive(prefix, null), ArchiveKind.rar, reason: name);
    }
  });

  test('stored, compressed and solid RAR5 hold the same files', () {
    final stored = _open(_list('$_fixtures/store.rar'));
    expect(stored, hasLength(4));
    for (final name in ['normal.rar', 'best_solid.rar']) {
      expect(_open(_list('$_fixtures/$name')), stored, reason: name);
    }
    expect(_open(_list('$_fixtures/synthetic_comic.cbr')), hasLength(4));
  });

  test('RAR4: the standard filters and a solid run', () {
    for (final name in ['audio', 'delta', 'e8', 'rgb']) {
      final files = _open(_list('$_fixtures/filter_$name.rar'));
      expect(files, hasLength(1), reason: name);
      expect(files.values.single.length, greaterThan(1000), reason: name);
    }
    expect(_open(_list('$_fixtures/solid_rar4.rar')), hasLength(5));
  });

  test('what PORTA does not read says why', () {
    final old = _list('$_fixtures/rar2_lz.rar');
    expect(old.items.single.blocked, ArchiveProblem.unsupported);
    // PPMd shows itself only when the data is looked at.
    final ppmd = _list('$_fixtures/solid_ppmd.rar');
    expect(
      () => extractEntry(ppmd, ppmd.items.first, '${_work.path}/out'),
      _problem(ArchiveProblem.unsupported),
    );
    for (final name in ['encrypted.rar', 'enc_rar4.rar']) {
      final listing = _list('$_fixtures/$name');
      expect(
        listing.items.where((item) => !item.folder).map((item) => item.blocked),
        everyElement(ArchiveProblem.encrypted),
        reason: name,
      );
    }
    for (final name in ['encrypted_headers.rar', 'hp_rar4.rar']) {
      expect(
        () => _list('$_fixtures/$name'),
        _problem(ArchiveProblem.encrypted),
        reason: name,
      );
    }
  });

  test('a solid run too large to hold is listed, not opened', () {
    final listing = _list(
      '$_fixtures/best_solid.rar',
      limits: const ArchiveLimits(entryBytes: 2000),
    );
    expect(
      listing.items.map((item) => item.blocked),
      contains(ArchiveProblem.tooLarge),
    );
  });

  test('a file behind an unreadable one in a solid run is not opened', () {
    final listing = _list(
      _made([
        _file([65], size: 1, content: [65], method: 0, encrypted: true),
        _file([65], size: 1, content: [65], method: 0, solid: true),
        _file([66], size: 1, content: [66], method: 0),
      ]),
    );
    expect(listing.items.map((item) => item.blocked), [
      ArchiveProblem.encrypted,
      ArchiveProblem.unsupported,
      null,
    ]);
  });

  group('a made-up file cannot ask for memory or time', () {
    final eight = List.filled(8, 65);

    test('a made block is read as meant', () {
      final path = _made([
        _file(
          _block(filters: [(0, 4), (4, 4)], letters: 8),
          size: 8,
          content: eight,
        ),
      ]);
      expect(_open(_list(path)).values.single, eight);
    });

    test('filters over one another', () {
      final path = _made([
        _file(
          _block(filters: [(0, 4), (2, 4)], letters: 8),
          size: 8,
          content: eight,
        ),
      ]);
      expect(_refusal(path), contains('overlap'));
    });

    test('a block claiming more than it holds', () {
      // The zeros past its end would read as letters, as many as asked for.
      final path = _made([
        _file(_block(claim: 60000), size: 4000, content: List.filled(4000, 65)),
      ]);
      expect(_refusal(path), contains('truncated RAR5 block'));
    });

    test('more files than the limit', () {
      final empty = _file([], size: 0, content: [], method: 0);
      final path = _made([for (var i = 0; i <= 100000; i++) empty]);
      expect(() => _list(path), _problem(ArchiveProblem.tooLarge));
    });

    test('a file claiming gigabytes', () {
      final path = _made([
        _file(_block(letters: 1), size: 3 << 30, content: [65]),
      ]);
      expect(_list(path).items.single.blocked, ArchiveProblem.tooLarge);
    });

    test('a long chain of filters over one region', () {
      const length = 0x10000;
      Rar4Filters chain(int count) {
        final filters = Rar4Filters()
          ..parse(_delta(length, first: true), _flags, 0);
        for (var i = 1; i < count; i++) {
          filters.parse(_delta(length), _flags, 0);
        }
        return filters;
      }

      chain(10).apply(Uint8List(length), 0, length);
      expect(
        () => chain(40).apply(Uint8List(length), 0, length),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('too much'),
          ),
        ),
      );
    });

    test('filters without end', () {
      final filters = Rar4Filters()..parse(_delta(16, first: true), _flags, 0);
      final again = _delta(16);
      expect(() {
        for (var i = 0; i < 200000; i++) {
          filters.parse(again, _flags, 0);
        }
      }, throwsFormatException);
    });

    test('a filter program of its own is not run', () {
      final bits = _Bits()
        ..put(3, 2)
        ..put(0, 32) // a new program
        ..put(3, 2)
        ..put(0, 32)
        ..put(3, 2)
        ..put(8, 32)
        ..put(3, 2)
        ..put(1, 32) // of one byte
        ..put(0, 8);
      expect(
        () =>
            Rar4Filters().parse(Uint8List.fromList(bits.bytes), 0x80 | 0x20, 0),
        throwsA(
          isA<UnreadableException>().having(
            (e) => e.problem,
            'problem',
            UnreadableProblem.unsupported,
          ),
        ),
      );
    });
  });

  test('cut and altered files end in a message, never in anything else', () {
    final random = Random(11);
    final watch = Stopwatch()..start();
    var refused = 0;
    for (final name in [
      'normal.rar',
      'best_solid.rar',
      'filter_delta.rar',
      'filter_rgb.rar',
      'solid_rar4.rar',
    ]) {
      final good = File('$_fixtures/$name').readAsBytesSync();
      for (var round = 0; round < 300; round++) {
        var bytes = Uint8List.fromList(good);
        if (round % 10 == 0) {
          bytes = bytes.sublist(0, 8 + random.nextInt(bytes.length - 8));
        } else {
          for (var i = 0; i <= random.nextInt(3); i++) {
            bytes[8 + random.nextInt(bytes.length - 8)] = random.nextInt(256);
          }
        }
        final path = '${_work.path}/bad.rar';
        File(path).writeAsBytesSync(bytes);
        try {
          _open(_list(path));
        } on ArchiveProblemException {
          refused++;
        }
      }
    }
    expect(refused, greaterThan(300));
    expect(watch.elapsed, lessThan(const Duration(seconds: 60)));
  });
}
