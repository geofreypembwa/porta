import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:porta/features/audio/data/json_file.dart';
import 'package:porta/features/documents/data/document_notes.dart';

void main() {
  late Directory directory;
  late File file;
  final book = Uri.parse('file:///books/a.pdf');
  final other = Uri.parse('file:///books/b.pdf');

  DocumentNotes open() =>
      DocumentNotes(file: JsonFile(() async => file, maxBytes: 4 << 20));

  DocumentMark mark({int page = 1, MarkKind kind = MarkKind.highlight}) =>
      DocumentMark(
        kind: kind,
        page: page,
        rects: const [MarkRect(1, 20, 50, 10)],
        excerpt: 'some words',
      );

  setUp(() {
    directory = Directory.systemTemp.createTempSync('porta-notes');
    file = File('${directory.path}/notes.json');
  });
  tearDown(() => directory.deleteSync(recursive: true));

  test('marks are kept per document and survive a restart', () async {
    final notes = open();
    await notes.add(book, [mark(), mark(page: 3, kind: MarkKind.strike)]);
    await notes.add(other, [
      DocumentMark(kind: MarkKind.note, page: 2, note: 'whole page'),
    ]);
    expect(notes.marksFor(book), hasLength(2));
    expect(notes.marksOnPage(book, 3).single.kind, MarkKind.strike);
    expect(notes.marksOnPage(book, 2), isEmpty);

    final again = open();
    await again.load();
    expect(again.marksFor(book).map((m) => m.page), [1, 3]);
    expect(again.marksFor(book).first.rects.single.right, 50);
    expect(again.marksFor(other).single.note, 'whole page');
    expect(again.marksFor(other).single.rects, isEmpty);
  });

  test(
    'removing a mark keeps the others; the last one clears the document',
    () async {
      final notes = open();
      await notes.add(book, [
        mark(),
        mark(kind: MarkKind.underline),
        mark(page: 2),
      ]);
      await notes.remove(book, notes.marksFor(book).first);
      expect(notes.marksFor(book).map((m) => m.kind), [
        MarkKind.underline,
        MarkKind.highlight,
      ]);
      await notes.remove(book, notes.marksFor(book).first);
      expect(notes.marksFor(book).single.page, 2);
      await notes.remove(book, notes.marksFor(book).single);
      expect(notes.documentCount, 0);
      await notes.add(book, [mark()]);
      await notes.clear();
      expect(notes.markCount, 0);
      final again = open();
      await again.load();
      expect(again.markCount, 0);
    },
  );

  test('a document cannot hold more than the limit of marks', () async {
    final notes = open();
    await notes.add(book, [
      for (var i = 0; i < DocumentNotes.maxMarksPerDocument; i++) mark(),
    ]);
    expect(() => notes.add(book, [mark()]), throwsStateError);
    expect(notes.marksFor(book), hasLength(DocumentNotes.maxMarksPerDocument));
  });

  test('the oldest document is dropped beyond the document limit', () async {
    final notes = open();
    for (var i = 0; i <= DocumentNotes.maxDocuments; i++) {
      await notes.add(Uri.parse('file:///books/$i.pdf'), [mark()]);
    }
    expect(notes.documentCount, DocumentNotes.maxDocuments);
    expect(notes.marksFor(Uri.parse('file:///books/0.pdf')), isEmpty);
    expect(
      notes.marksFor(
        Uri.parse('file:///books/${DocumentNotes.maxDocuments}.pdf'),
      ),
      hasLength(1),
    );
  });

  test(
    'damaged or hostile files load as far as they can, never crash',
    () async {
      file.writeAsStringSync('not json at all');
      final broken = open();
      await broken.load();
      expect(broken.markCount, 0);

      file.writeAsStringSync(
        jsonEncode({
          'docs': {
            book.toString(): [
              {
                'k': 'highlight',
                'p': 2,
                'r': [
                  [1, 2, 3, 4],
                  [1, 2],
                  'x',
                ],
                'c': 5,
              },
              {'k': 'sparkle', 'p': 2, 'c': 5},
              {'k': 'note', 'p': 0, 'c': 5},
              {'k': 'note', 'p': 4, 'n': 'x' * 5000, 'c': 5},
              'junk',
            ],
            other.toString(): 'not a list',
          },
        }),
      );
      final notes = open();
      await notes.load();
      final marks = notes.marksFor(book);
      expect(marks, hasLength(2));
      expect(marks.first.rects, hasLength(1));
      expect(marks.last.note.length, DocumentMark.maxNote);
      expect(notes.marksFor(other), isEmpty);
    },
  );
}
