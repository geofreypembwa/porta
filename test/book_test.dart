import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/features/documents/books/book.dart';
import 'package:porta/features/documents/books/book_screen.dart';
import 'package:porta/features/documents/books/epub.dart';
import 'package:porta/features/documents/books/fb2.dart';
import 'package:porta/features/documents/books/html_blocks.dart';
import 'package:porta/features/documents/books/mobi.dart';
import 'package:porta/features/documents/data/document_store.dart';
import 'package:porta/features/documents/document_services.dart';
import 'package:porta/features/documents/domain/document_item.dart';
import 'package:porta/features/documents/formats/markdown.dart';
import 'package:porta/features/documents/simple/compound_file.dart';
import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/files/file_router.dart';

import 'support/test_file_access.dart';

// story.epub was saved by LibreOffice.
Uint8List _story() => File('test/fixtures/books/story.epub').readAsBytesSync();

String _words(Block block) => block.runs.map((run) => run.text).join();

List<String> _lines(BookPart part) => part.blocks.map(_words).toList();

Uint8List _zip(Map<String, String> parts) {
  final archive = Archive();
  for (final MapEntry(:key, :value) in parts.entries) {
    archive.addFile(ArchiveFile.string(key, value));
  }
  return Uint8List.fromList(ZipEncoder().encodeBytes(archive));
}

Map<String, String> _epub({String? encryption}) => {
  'mimetype': 'application/epub+zip',
  'META-INF/encryption.xml': ?encryption,
  'META-INF/container.xml':
      '<container><rootfiles><rootfile full-path="OPS/book.opf"/>'
      '</rootfiles></container>',
  'OPS/book.opf':
      '<package xmlns:dc="d"><metadata><dc:title>Made</dc:title></metadata>'
      '<manifest>'
      '<item id="t" href="nav/toc.ncx" media-type="application/x-dtbncx+xml"/>'
      '<item id="a" href="text/one%20a.xhtml"/><item id="b" href="text/b.xhtml"/>'
      '</manifest><spine toc="t"><itemref idref="a"/><itemref idref="gone"/>'
      '<itemref idref="b"/></spine></package>',
  'OPS/nav/toc.ncx':
      '<ncx><navMap><navPoint><navLabel><text>Opening</text></navLabel>'
      '<content src="../text/one%20a.xhtml#top"/></navPoint></navMap></ncx>',
  'OPS/text/one a.xhtml':
      '<html><head><title>no</title><style>p{}</style></head><body>'
      '<p>First <b>bold</b> words.</p><script>alert(1)</script></body></html>',
  'OPS/text/b.xhtml': '<html><body><h2>Second</h2><p>More.</p></body></html>',
};

String _encrypted(String algorithm) =>
    '<encryption><EncryptedData><EncryptionMethod Algorithm="$algorithm"/>'
    '</EncryptedData></encryption>';

/// A MOBI whose text is [records], already packed as [packing] says.
Uint8List _mobi(
  List<List<int>> records, {
  int packing = 1,
  int encryption = 0,
  int flags = 0,
  String title = 'Small book',
}) {
  final head = Uint8List(0x100 + title.length);
  final view = ByteData.sublistView(head);
  view.setUint16(0, packing);
  view.setUint16(8, records.length);
  view.setUint16(10, 4096);
  view.setUint16(12, encryption);
  head.setAll(16, ascii.encode('MOBI'));
  view.setUint32(20, 0xe8);
  view.setUint32(28, 65001);
  view.setUint32(0x54, 0x100);
  view.setUint32(0x58, title.length);
  view.setUint16(0xf2, flags);
  head.setAll(0x100, utf8.encode(title));

  final all = [head, ...records];
  final header = Uint8List(78 + all.length * 8);
  final top = ByteData.sublistView(header);
  header.setAll(60, ascii.encode('BOOKMOBI'));
  top.setUint16(76, all.length);
  var at = header.length;
  for (var i = 0; i < all.length; i++) {
    top.setUint32(78 + i * 8, at);
    at += all[i].length;
  }
  return Uint8List.fromList([...header, for (final part in all) ...part]);
}

const _fb2 =
    '<?xml version="1.0" encoding="utf-8"?>'
    '<FictionBook><description><title-info>'
    '<author><first-name>Ada</first-name><last-name>Writer</last-name></author>'
    '<book-title>Tales</book-title></title-info></description>'
    '<body><title><p>Tales</p></title>'
    '<section><title><p>One</p></title><p>A <emphasis>soft</emphasis> start.</p>'
    '<section><title><p>Inside</p></title><p>Deeper.</p></section></section>'
    '<section><title><p>Two</p></title><poem><stanza><v>A line</v></stanza>'
    '</poem></section></body>'
    '<body name="notes"><section><p>A note.</p></section></body>'
    '<binary id="c">AAAA</binary></FictionBook>';

void main() {
  Matcher problem(SimpleViewProblem expected) => throwsA(
    isA<SimpleViewException>().having((e) => e.problem, 'problem', expected),
  );

  test('an EPUB gives its chapters, names and words', () {
    final book = readEpub(_story());
    expect(book.title, 'A Porta story');
    expect(book.author, 'Test Writer');
    expect(book.parts.map((p) => p.title), [
      'The first chapter',
      'The second chapter',
      'The last chapter',
    ]);
    expect(_lines(book.parts.first), contains('It begins here, with Тест 東京.'));
    expect(_lines(book.parts[1]), contains('Line 29 of the second chapter.'));
  });

  test('names come from the contents page; missing parts are passed over', () {
    final book = readEpub(_zip(_epub()));
    expect(book.parts.map((p) => p.title), ['Opening', 'Second']);
    expect(_lines(book.parts.first), ['First bold words.']);
    expect(book.parts.first.blocks.single.runs[1].bold, isTrue);
  });

  test('a locked book is refused, scrambled fonts are not a lock', () {
    final scrambled = _encrypted('http://www.idpf.org/2008/embedding');
    expect(readEpub(_zip(_epub(encryption: scrambled))).parts, hasLength(2));
    expect(
      () => readEpub(
        _zip(
          _epub(
            encryption: _encrypted(
              'http://www.w3.org/2001/04/xmlenc#aes128-cbc',
            ),
          ),
        ),
      ),
      problem(SimpleViewProblem.protected),
    );
  });

  test('an FB2 gives a part for each section, without the notes', () {
    final book = readFb2(utf8.encode(_fb2));
    expect(book.title, 'Tales');
    expect(book.author, 'Ada Writer');
    expect(book.parts.map((p) => p.title), ['Tales', 'One', 'Two']);
    expect(_lines(book.parts[1]), [
      'One',
      'A soft start.',
      'Inside',
      'Deeper.',
    ]);
    expect(book.parts[1].blocks[1].runs[1].italic, isTrue);
    expect(_lines(book.parts[2]), ['Two', 'A line']);
  });

  test('a Cyrillic FB2 saved in Windows-1251 is read', () {
    // "Мир ё" in Windows-1251.
    final bytes = [
      ...ascii.encode(
        '<?xml version="1.0" encoding="windows-1251"?><FictionBook><body>'
        '<section><p>',
      ),
      0xcc, 0xe8, 0xf0, 0x20, 0xb8, //
      ...ascii.encode('</p></section></body></FictionBook>'),
    ];
    final book = readFb2(Uint8List.fromList(bytes));
    expect(_lines(book.parts.single), ['Мир ё']);
  });

  test('a MOBI is unpacked, parted and stripped of its trailers', () {
    // "abcabcabc" as three letters and a copy of six reaching back three,
    // then a space and "X" in one byte, and a run of two plain bytes.
    final packed = [
      ...'<p>abc'.codeUnits,
      0x80, (3 << 3) | 3, // six from three back
      0xd8, // space, X
      2, 0xc3, 0xa9, // é as two plain bytes
      ...'</p><mbp:pagebreak/><h1>Next</h1><p>done</p>'.codeUnits,
    ];
    final book = readMobi(
      _mobi(
        // One shared byte and its count, then a note of two bytes.
        [
          [...packed, 0x7a, 0x01, 0x05, 0x82],
        ],
        packing: 2,
        flags: 3,
      ),
    );
    expect(book.title, 'Small book');
    expect(_lines(book.parts.first), ['abcabcabc Xé']);
    expect(book.parts[1].title, 'Next');
    expect(_lines(book.parts[1]), ['Next', 'done']);
  });

  test('locked, unknown and false MOBI files are refused', () {
    final one = ['<p>x</p>'.codeUnits];
    expect(
      () => readMobi(_mobi(one, encryption: 2)),
      problem(SimpleViewProblem.protected),
    );
    expect(
      () => readMobi(_mobi(one, packing: 17480)),
      problem(SimpleViewProblem.unsupported),
    );
    // A copy reaching back before the start.
    expect(
      () => readMobi(
        _mobi([
          [0x80, (9 << 3)],
        ], packing: 2),
      ),
      problem(SimpleViewProblem.damaged),
    );
  });

  test('a page keeps its words and drops what could act', () {
    final blocks = htmlBlocks(
      '<ol><li>one</li><li><p>two</p></li></ol><ul><li>dot</li></ul>'
      '<blockquote>said</blockquote><pre>a\n b</pre>'
      '<table><tr><td>c</td><td>d</td></tr></table>'
      '<img src="https://example.com/x.png" alt="a cat">'
      '<iframe src="https://example.com"></iframe>'
      '<a href="https://example.com">link</a>',
    );
    expect(
      [for (final b in blocks) '${b.marker}${b.text}${_words(b)}'],
      [
        '1.one',
        '2.two',
        '•dot',
        'said',
        'a\n b',
        'c | d',
        '[Picture: a cat] link',
      ],
    );
    expect(blocks[3].quote, 1);
    expect(blocks[4].kind, BlockKind.code);
    // Deep nesting is walked without running out of stack.
    final deep = htmlBlocks('${'<div>' * 20000}deep');
    expect(_words(deep.single), 'deep');
  });

  test('long chapters are cut into parts and books have a limit', () {
    final builder = BookBuilder();
    final block = Block(BlockKind.paragraph, runs: [Run('x' * 4000)]);
    builder.add('Long', List.filled(20, block));
    final parts = builder.parts;
    expect(parts, hasLength(3));
    expect(parts.map((p) => p.continued), [false, true, true]);
    expect(parts.fold(0, (n, p) => n + p.blocks.length), 20);
    expect(
      () => builder.add('More', List.filled(2200, block)),
      problem(SimpleViewProblem.tooLarge),
    );
    expect(() => BookBuilder().build(), problem(SimpleViewProblem.damaged));
  });

  test('cut and scrambled books fail cleanly', () {
    final readers = <(Uint8List, Book Function(Uint8List))>[
      (_story(), readEpub),
      (Uint8List.fromList(utf8.encode(_fb2)), readFb2),
      (
        _mobi(['<p>some words to scramble</p>'.codeUnits], packing: 2),
        readMobi,
      ),
    ];
    final random = Random(11);
    for (final (bytes, read) in readers) {
      for (var round = 0; round < 400; round++) {
        var broken = Uint8List.fromList(bytes);
        for (var i = 0; i <= round % 6; i++) {
          broken[random.nextInt(broken.length)] = random.nextInt(256);
        }
        if (round % 5 == 0) {
          broken = broken.sublist(0, random.nextInt(broken.length));
        }
        try {
          read(broken);
        } on SimpleViewException {
          // The expected way to fail.
        }
      }
    }
  });

  test('books are routed by how they begin', () async {
    Future<FileRoute> route(String name, List<int> bytes) =>
        routeFile(memorySelection(name, bytes));
    BookKind kind(FileRoute route) => (route as BookRoute).kind;
    expect(kind(await route('story.epub', _story())), BookKind.epub);
    // LibreOffice puts the mark first, so the name is not needed.
    expect(kind(await route('shared', _story())), BookKind.epub);
    expect(kind(await route('made.epub', _zip(_epub()))), BookKind.epub);
    expect(kind(await route('tales.fb2', utf8.encode(_fb2))), BookKind.fb2);
    expect(kind(await route('tales.xml', utf8.encode(_fb2))), BookKind.fb2);
    expect(
      kind(await route('x.azw3', _mobi(['<p>x</p>'.codeUnits]))),
      BookKind.mobi,
    );
  });

  testWidgets('parts turn, contents jump, and the place is kept', (
    tester,
  ) async {
    final store = DocumentStore();
    await tester.runAsync(() => store.setResume(ResumeMode.automatic));
    final reference = Uri.file('/books/story.epub');
    final bytes = _story();

    Future<void> open() async {
      await tester.pumpWidget(
        DocumentScope(
          services: DocumentServices(store: store),
          child: MaterialApp(
            home: BookScreen(
              key: UniqueKey(),
              file: SelectedFile(
                details: const FileDetails(name: 'story.epub'),
                access: TestFileAccess(bytes),
                reference: reference,
              ),
              kind: BookKind.epub,
            ),
          ),
        ),
      );
      // The book is read on another isolate, which needs real time.
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await open();
    expect(find.textContaining('It begins here'), findsOneWidget);
    await tester.tap(find.byTooltip('Next part'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Line 0 of'), findsOneWidget);
    await tester.tap(find.text('Contents'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'The last chapter'));
    await tester.pumpAndSettle();
    expect(find.text('The end.'), findsOneWidget);

    await tester.pump(const Duration(seconds: 9));
    expect(store.position(reference)!.unit, PositionUnit.part);
    expect(store.position(reference)!.label, 'Part 3 of 3');
    await tester.pumpWidget(const SizedBox());
    await open();
    expect(find.text('The end.'), findsOneWidget);
    // Lets the message about resuming leave.
    await tester.pumpAndSettle(const Duration(seconds: 10));
  });
}
