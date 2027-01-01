import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/features/documents/document_screen.dart';
import 'package:porta/features/documents/formats/info_cards.dart';
import 'package:porta/features/documents/formats/markdown.dart';
import 'package:porta/features/documents/text_format.dart';
import 'package:porta/features/files/file_router.dart';

import 'support/test_file_access.dart';

String words(Block block) => block.runs.map((r) => r.text).join();

void main() {
  group('Markdown', () {
    test('reads headings, paragraphs, lists, quotes, code and rules', () {
      final blocks = parseMarkdown(
        '# Title #\n'
        '\n'
        'one\ntwo\n'
        '\n'
        '- first\n  - deeper\n3. third\n- [x] done\n'
        '\n'
        '> quoted\n'
        '\n'
        '```dart\nvar a = **1**;\n\n```\n'
        '\n'
        'Under\n---\n'
        '\n'
        '***\n',
      );
      expect(blocks.map((b) => b.kind), [
        BlockKind.heading,
        BlockKind.paragraph,
        BlockKind.item,
        BlockKind.item,
        BlockKind.item,
        BlockKind.item,
        BlockKind.paragraph,
        BlockKind.code,
        BlockKind.heading,
        BlockKind.rule,
      ]);
      expect(words(blocks[0]), 'Title');
      expect(words(blocks[1]), 'one two');
      expect(blocks[2].marker, '•');
      expect(blocks[3].level, 1);
      expect(blocks[4].marker, '3.');
      expect(blocks[5].marker, '☑');
      expect(words(blocks[5]), 'done');
      expect(blocks[6].quote, 1);
      expect(blocks[7].text, 'var a = **1**;\n');
      expect(blocks[8].level, 2);
    });

    test('marks words, and leaves unmatched marks as they are', () {
      final runs = parseInline('a **b** *c* `*d*` ~~e~~ snake_case 2 * 3');
      expect(runs.map((r) => r.text).join(), 'a b c *d* e snake_case 2 * 3');
      expect(runs.firstWhere((r) => r.text == 'b').bold, isTrue);
      expect(runs.firstWhere((r) => r.text == 'c').italic, isTrue);
      expect(runs.firstWhere((r) => r.text == '*d*').code, isTrue);
      expect(runs.firstWhere((r) => r.text == 'e').strike, isTrue);
      expect(parseInline('**open').single.text, '**open');
      expect(parseInline('file_name_here').single.text, 'file_name_here');
    });

    test('names links and pictures without following them', () {
      final runs = parseInline(
        '[site](https://example.com) ![cat](https://example.com/c.png)',
      );
      expect(
        runs.map((r) => r.text).join(),
        'site (https://example.com) [Picture: cat]',
      );
    });

    test('reads a table and repeats its headings when it is long', () {
      final rows = [for (var i = 0; i < 70; i++) '| $i | x |'].join('\n');
      final tables = parseMarkdown('| n | v |\n|:--|--:|\n$rows\n');
      expect(tables, hasLength(2));
      expect(tables[0].rows, hasLength(51));
      expect(tables[1].rows, hasLength(21));
      expect(tables[1].rows.first.first.single.text, 'n');
    });

    test('hostile lines do not take long', () {
      final watch = Stopwatch()..start();
      parseMarkdown('${'[' * 200000}\n\n${'*a' * 200000}\n${'|' * 200000}');
      parseMarkdown('${'> ' * 5000}x\n' * 50);
      parseMarkdown('word\n' * 200000);
      expect(watch.elapsed, lessThan(const Duration(seconds: 10)));
    });
  });

  group('contacts and calendars', () {
    test('reads a contact and leaves its picture out', () {
      final cards = parseContacts(
        'BEGIN:VCARD\r\n'
        'VERSION:3.0\r\n'
        'N:Doe;Jane;;Dr;\r\n'
        'item1.TEL;TYPE=CELL:+255 700 000\r\n'
        'EMAIL;TYPE=WORK:jane@example.com\r\n'
        'ADR;TYPE=HOME:;;1 Long\r\n  Road;Town;;;\r\n'
        'PHOTO;ENCODING=b:AAAA\r\n'
        'NOTE:two\\nlines\\, here\r\n'
        'END:VCARD\r\n',
      );
      final card = cards.single;
      expect(card.title, 'Dr Jane Doe');
      expect(card.fields, [
        ('Phone · mobile', '+255 700 000'),
        ('Email · work', 'jane@example.com'),
        ('Address · home', '1 Long Road, Town'),
        ('Note', 'two\nlines, here'),
      ]);
    });

    test('reads an old card in quoted-printable', () {
      final card = parseContacts(
        'BEGIN:VCARD\nVERSION:2.1\n'
        'FN;CHARSET=UTF-8;ENCODING=QUOTED-PRINTABLE:Jos=C3=\n=A9\n'
        'END:VCARD\n',
      ).single;
      expect(card.title, 'José');
    });

    test('reads events, not their alarms', () {
      final cards = parseCalendar(
        'BEGIN:VCALENDAR\n'
        'BEGIN:VEVENT\n'
        'SUMMARY:Holiday\n'
        'DTSTART;VALUE=DATE:20270110\n'
        'DTEND;VALUE=DATE:20270111\n'
        'RRULE:FREQ=YEARLY\n'
        'BEGIN:VALARM\nDESCRIPTION:ring\nEND:VALARM\n'
        'END:VEVENT\n'
        'BEGIN:VEVENT\n'
        'SUMMARY:Call\n'
        'DTSTART;TZID=Africa/Dar_es_Salaam:20270112T093000\n'
        'END:VEVENT\n'
        'END:VCALENDAR\n',
      );
      expect(cards[0].title, 'Holiday');
      expect(cards[0].fields, [
        ('Starts', '10 Jan 2027'),
        ('Repeats', 'Every year'),
      ]);
      expect(cards[1].fields, [
        ('Starts', '12 Jan 2027, 09:30 (AFRICA/DAR_ES_SALAAM)'),
      ]);
    });

    test('nonsense gives no cards', () {
      expect(parseContacts('hello'), isEmpty);
      expect(parseCalendar('BEGIN:VEVENT\nSUMMARY:never ends'), isEmpty);
    });
  });

  test('new names are read as text', () async {
    Future<Object> route(String name) async =>
        routeFile(memorySelection(name, utf8.encode('x = 1\n')));
    for (final (name, format) in [
      ('a.md', TextFormat.markdown),
      ('a.vcf', TextFormat.contacts),
      ('a.ics', TextFormat.calendar),
      ('a.srt', TextFormat.plain),
      ('a.php', TextFormat.source),
      ('a.diff', TextFormat.source),
    ]) {
      expect(((await route(name)) as TextRoute).format, format, reason: name);
    }
  });

  testWidgets('Markdown opens formatted and can show its source', (
    tester,
  ) async {
    final file = memorySelection('a.md', utf8.encode('# Big\n\nsome *words*'));
    await tester.pumpWidget(
      MaterialApp(
        home: DocumentScreen(file: file, format: TextFormat.markdown),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pumpAndSettle();
    expect(find.text('Big', findRichText: true), findsOneWidget);
    expect(find.text('some words', findRichText: true), findsOneWidget);
    await tester.tap(find.text('View source'));
    await tester.pumpAndSettle();
    expect(find.textContaining('# Big', findRichText: true), findsOneWidget);
  });

  testWidgets('a .vcf with no cards shows its words', (tester) async {
    final file = memorySelection('a.vcf', utf8.encode('not a card'));
    await tester.pumpWidget(
      MaterialApp(
        home: DocumentScreen(file: file, format: TextFormat.contacts),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pumpAndSettle();
    expect(find.text('not a card', findRichText: true), findsOneWidget);
    expect(find.text('View source'), findsNothing);
  });
}
