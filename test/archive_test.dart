import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/features/archives/archive_reader.dart';
import 'package:porta/features/archives/archive_screen.dart';
import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/files/file_router.dart';

import 'support/test_file_access.dart';

// The fixtures were made with zip, tar, gzip, bzip2 and xz.
const _fixtures = 'test/fixtures/archives';

void main() {
  late Directory temp;
  setUp(() => temp = Directory.systemTemp.createTempSync('porta-test-'));
  tearDown(() => temp.deleteSync(recursive: true));

  ArchiveListing list(
    String path,
    ArchiveKind kind, {
    String? name,
    ArchiveLimits limits = const ArchiveLimits(),
  }) => listArchive(
    path,
    kind,
    workspace: temp.path,
    name: name ?? path.split('/').last,
    limits: limits,
  );

  ArchiveItem item(ArchiveListing listing, String path) =>
      listing.items.firstWhere((i) => i.parts.join('/') == path);

  String read(ArchiveListing listing, ArchiveItem entry) {
    final target = '${temp.path}/out';
    extractEntry(listing, entry, target);
    return File(target).readAsStringSync();
  }

  String write(String name, List<int> bytes) {
    final path = '${temp.path}/$name';
    File(path).writeAsBytesSync(bytes);
    return path;
  }

  Matcher problem(ArchiveProblem expected) => throwsA(
    isA<ArchiveProblemException>().having(
      (e) => e.problem,
      'problem',
      expected,
    ),
  );

  final long = '${'long-' * 30}.txt';

  for (final (name, kind) in [
    ('sample.zip', ArchiveKind.zip),
    ('sample.tar', ArchiveKind.tar),
    ('pax.tar', ArchiveKind.tar),
    ('sample.tar.gz', ArchiveKind.gzip),
    ('sample.tar.bz2', ArchiveKind.bzip2),
    ('sample.tar.xz', ArchiveKind.xz),
  ]) {
    test('lists and reads $name', () {
      final listing = list('$_fixtures/$name', kind);
      expect(read(listing, item(listing, 'readme.md')), '# Title\n');
      expect(
        read(listing, item(listing, 'docs/hello.txt')),
        'hello from porta\n',
      );
      expect(read(listing, item(listing, 'docs/$long')), 'x');
      if (name != 'pax.tar') {
        expect(item(listing, 'empty').folder, isTrue);
        final link = item(listing, 'link');
        expect(link.blocked, ArchiveProblem.unsupported);
        expect(() => read(listing, link), problem(ArchiveProblem.unsupported));
      }
    });
  }

  test('a single compressed file is named after its archive', () {
    final listing = list('$_fixtures/hello.txt.gz', ArchiveKind.gzip);
    expect(listing.items.single.name, 'hello.txt');
    expect(read(listing, listing.items.single), 'hello from porta\n');
  });

  test('a protected entry is listed and not opened', () {
    final listing = list('$_fixtures/locked.zip', ArchiveKind.zip);
    final entry = listing.items.single;
    expect(entry.blocked, ArchiveProblem.encrypted);
    expect(() => read(listing, entry), problem(ArchiveProblem.encrypted));
  });

  List<int> zip(Map<String, List<int>> files) {
    final archive = Archive();
    for (final MapEntry(:key, :value) in files.entries) {
      archive.addFile(ArchiveFile.bytes(key, Uint8List.fromList(value)));
    }
    return ZipEncoder().encodeBytes(archive);
  }

  test('names are cleaned before they are shown', () {
    final path = write(
      'names.zip',
      zip({
        '../../etc/passwd': [1],
        '/abs/x': [2],
        r'a\..\b': [3],
        'bad\u202ename\n.txt': [4],
      }),
    );
    final listing = list(path, ArchiveKind.zip);
    expect(listing.items.map((i) => i.parts.join('/')), [
      'etc/passwd',
      'abs/x',
      'a/b',
      'bad_name_.txt',
    ]);
  });

  test('limits hold for entries, containers and counts', () {
    final zeros = Uint8List(200000);
    final path = write('zeros.zip', zip({'a': zeros, 'b': zeros}));
    final small = list(
      path,
      ArchiveKind.zip,
      limits: const ArchiveLimits(entryBytes: 1000, entries: 1),
    );
    expect(small.cut, isTrue);
    expect(small.items.single.blocked, ArchiveProblem.tooLarge);

    final bomb = write('zeros.gz', gzip.encode(Uint8List(4 * 1024 * 1024)));
    for (final limit in [1000, 3 * 1024 * 1024]) {
      expect(
        () => list(
          bomb,
          ArchiveKind.gzip,
          limits: ArchiveLimits(containerBytes: limit),
        ),
        problem(ArchiveProblem.tooLarge),
      );
    }
    for (final (name, kind) in [
      ('sample.tar.bz2', ArchiveKind.bzip2),
      ('sample.tar.xz', ArchiveKind.xz),
    ]) {
      expect(
        () => list(
          '$_fixtures/$name',
          kind,
          limits: const ArchiveLimits(containerBytes: 1000),
        ),
        throwsA(isA<ArchiveProblemException>()),
        reason: name,
      );
    }
  });

  test('an entry that unpacks past what it declares is refused', () {
    final bytes = Uint8List.fromList(zip({'a': Uint8List(100000)}));
    // Say it is 10 bytes, in the table at the end.
    final data = ByteData.sublistView(bytes);
    var at = bytes.length - 22;
    final table = data.getUint32(at + 16, Endian.little);
    data.setUint32(table + 24, 10, Endian.little);
    final listing = list(write('lies.zip', bytes), ArchiveKind.zip);
    expect(listing.items.single.size, 10);
    expect(
      () => read(listing, listing.items.single),
      throwsA(isA<ArchiveProblemException>()),
    );
    expect(File('${temp.path}/out').existsSync(), isFalse);
  });

  test('a GZIP of several parts is read whole', () {
    final path = write('two.gz', [
      ...gzip.encode(utf8.encode('hello ')),
      ...gzip.encode(utf8.encode('world')),
    ]);
    final listing = list(path, ArchiveKind.gzip);
    expect(read(listing, listing.items.single), 'hello world');
  });

  test('a cut GZIP whose end looks like a trailer is still caught', () {
    // Stored as they are, so the file can be cut to end in "5" as a size.
    final content = [...utf8.encode('abcdefgh'), 5, 0, 0, 0, 9, 9];
    final whole = GZipCodec(level: 0).encode(content);
    final end = whole.length - 8 - 2;
    expect(whole.sublist(end - 4, end), [5, 0, 0, 0]);
    expect(
      () => list(write('cut.gz', whole.sublist(0, end)), ArchiveKind.gzip),
      problem(ArchiveProblem.damaged),
    );
  });

  test('damaged archives say so', () {
    final good = File('$_fixtures/sample.zip').readAsBytesSync();
    for (final (name, kind, bytes) in [
      ('a.zip', ArchiveKind.zip, good.sublist(0, good.length ~/ 2)),
      ('b.zip', ArchiveKind.zip, utf8.encode('PK\x03\x04 nonsense')),
      ('a.tar', ArchiveKind.tar, Uint8List(700)..fillRange(0, 700, 65)),
      ('a.gz', ArchiveKind.gzip, [0x1f, 0x8b, 0x08, 1, 2, 3, 4, 5]),
      ('a.xz', ArchiveKind.xz, [0xfd, 0x37, 0x7a, 0x58, 0x5a, 0, 9, 9, 9]),
      ('a.bz2', ArchiveKind.bzip2, utf8.encode('BZh9 nonsense here')),
      // Cut short.
      for (final (ending, kind) in [
        ('gz', ArchiveKind.gzip),
        ('bz2', ArchiveKind.bzip2),
        ('xz', ArchiveKind.xz),
      ])
        for (final less in [1, 40])
          (
            'cut$less.$ending',
            kind,
            () {
              final whole = File('$_fixtures/sample.tar.$ending')
                  .readAsBytesSync();
              return whole.sublist(0, whole.length - less);
            }(),
          ),
    ]) {
      expect(
        () => list(write(name, bytes), kind),
        throwsA(isA<ArchiveProblemException>()),
        reason: name,
      );
    }
  });

  test('archives are routed by their bytes, documents are not', () async {
    Future<FileRoute> route(String path, {String? name}) => routeFile(
      SelectedFile(
        details: FileDetails(name: name ?? path.split('/').last),
        access: LocalFileAccess(path),
      ),
    );
    for (final name in [
      'sample.zip',
      'sample.tar',
      'sample.tar.gz',
      'sample.tar.bz2',
      'sample.tar.xz',
    ]) {
      expect(await route('$_fixtures/$name'), isA<ArchiveRoute>());
    }
    final book = await route('$_fixtures/sample.zip', name: 'paged.xps');
    expect(book, isA<MetadataRoute>());
    final word = await route('$_fixtures/sample.zip', name: 'a.docx');
    expect(word, isA<OfficeProblemRoute>());
    final words = await routeFile(
      memorySelection('a.txt', utf8.encode('BZh is how it starts')),
    );
    expect(words, isA<TextRoute>());
  });

  testWidgets('folders are walked and an entry opens in its viewer', (
    tester,
  ) async {
    // Isolates and files need real time.
    Future<void> settle() async {
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    final file = SelectedFile(
      details: const FileDetails(name: 'sample.zip'),
      access: LocalFileAccess('$_fixtures/sample.zip'),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: ArchiveScreen(file: file, kind: ArchiveKind.zip),
      ),
    );
    await settle();
    expect(find.text('ZIP archive · 4 files'), findsOneWidget);
    await tester.tap(find.text('docs'));
    await settle();
    expect(find.text('hello.txt'), findsOneWidget);
    await tester.tap(find.text('hello.txt'));
    await settle();
    expect(
      find.textContaining('hello from porta', findRichText: true),
      findsOneWidget,
    );
    // Back leaves the entry, then the folder.
    await tester.binding.handlePopRoute();
    await settle();
    expect(find.text('hello.txt'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await settle();
    expect(find.text('readme.md'), findsOneWidget);
  });
}
