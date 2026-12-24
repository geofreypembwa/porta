import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart' show Pdfrx;
import 'package:porta/features/documents/document_services.dart';
import 'package:porta/features/documents/domain/document_format.dart';
import 'package:porta/features/documents/domain/document_item.dart';
import 'package:porta/features/documents/presentation/document_list_view.dart';
import 'package:porta/features/documents/presentation/document_preview_cards.dart';
import 'package:porta/features/documents/presentation/document_thumbnails.dart';
import 'package:porta/features/documents/spreadsheet/sheet_model.dart';
import 'package:porta/features/files/file_details.dart';

DocumentItem _item(
  String name, {
  int size = 1000,
  String scheme = 'file',
  String folder = '/docs',
}) => DocumentItem(
  reference: scheme == 'file'
      ? Uri.file('$folder/$name')
      : Uri.parse('$scheme://x/$name'),
  details: FileDetails(name: name, byteLength: size),
);

/// How many pixels of [image] differ from the card's paper colour.
Future<int> _marked(ui.Image image) async {
  final data = (await image.toByteData())!;
  final corner = [for (var i = 0; i < 4; i++) data.getUint8(i)];
  var marked = 0;
  for (var i = 0; i < data.lengthInBytes; i += 4) {
    for (var c = 0; c < 4; c++) {
      if (data.getUint8(i + c) != corner[c]) {
        marked++;
        break;
      }
    }
  }
  return marked;
}

/// How many pixels of [image] are not (nearly) white or transparent.
Future<int> _inkPixels(ui.Image image) async {
  final data = (await image.toByteData())!;
  var ink = 0;
  for (var i = 0; i < data.lengthInBytes; i += 4) {
    final alpha = data.getUint8(i + 3);
    if (alpha < 200) continue;
    final sum = data.getUint8(i) + data.getUint8(i + 1) + data.getUint8(i + 2);
    if (sum < 3 * 200) ink++;
  }
  return ink;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('what gets a picture', () {
    test('kinds follow the file type', () {
      PreviewKind? kind(String name) => DocumentThumbnails.kindOf(_item(name));
      expect(kind('a.pdf'), PreviewKind.pdf);
      expect(kind('a.docx'), PreviewKind.office);
      expect(kind('a.pptx'), PreviewKind.office);
      expect(kind('a.xlsx'), PreviewKind.workbook);
      expect(kind('a.xlsm'), PreviewKind.workbook);
      expect(kind('a.csv'), PreviewKind.delimited);
      expect(kind('a.tsv'), PreviewKind.delimited);
      expect(kind('a.html'), PreviewKind.html);
      expect(kind('a.txt'), PreviewKind.text);
      expect(kind('a.json'), PreviewKind.text);
      expect(kind('a.md'), PreviewKind.text);
      expect(kind('a.doc'), isNull, reason: 'not supported, so icon only');
      expect(kind('a.epub'), isNull);
      expect(kind('noextension'), isNull);
    });

    test('only plain files within the limits are drawn', () async {
      final calls = <String>[];
      final thumbnails = DocumentThumbnails(
        maxBytes: 5000,
        maxOfficeBytes: 3000,
        render: (path, kind, width) async {
          calls.add(path);
          return null;
        },
      );
      await thumbnails.of(_item('huge.pdf', size: 6000));
      await thumbnails.of(_item('huge.docx', size: 4000));
      await thumbnails.of(_item('huge.xlsx', size: 4000));
      await thumbnails.of(_item('shared.pdf', scheme: 'content'));
      await thumbnails.of(_item('old.doc'));
      expect(calls, isEmpty);
      await thumbnails.of(_item('ok.pdf'));
      await thumbnails.of(_item('ok.docx', size: 2000));
      // Only the start of text is read, so its size does not matter.
      await thumbnails.of(_item('big.txt', size: 900000000));
      await thumbnails.of(_item('big.csv', size: 900000000));
      expect(calls, [
        '/docs/ok.pdf',
        '/docs/ok.docx',
        '/docs/big.txt',
        '/docs/big.csv',
      ]);
    });

    test(
      'a picture is made once, one at a time, and failures are quiet',
      () async {
        var running = 0;
        var peak = 0;
        final calls = <String>[];
        final thumbnails = DocumentThumbnails(
          maxEntries: 2,
          render: (path, kind, width) async {
            calls.add(path);
            running++;
            peak = running > peak ? running : peak;
            await Future<void>.delayed(const Duration(milliseconds: 5));
            running--;
            if (path.endsWith('bad.pdf')) throw const FormatException('bad');
            return null;
          },
        );
        await Future.wait([
          thumbnails.of(_item('a.pdf')),
          thumbnails.of(_item('a.pdf')),
          thumbnails.of(_item('bad.pdf')),
          thumbnails.of(_item('c.pdf')),
        ]);
        expect(peak, 1, reason: 'never two renders at once');
        expect(calls.where((c) => c.endsWith('a.pdf')), hasLength(1));
        await thumbnails.of(_item('a.pdf'));
        expect(
          calls.where((c) => c.endsWith('a.pdf')),
          hasLength(2),
          reason: 'the oldest entry was dropped when the cache filled',
        );
      },
    );

    test('a picture nobody waits for any more is not made', () async {
      final calls = <String>[];
      final thumbnails = DocumentThumbnails(
        render: (path, kind, width) async {
          calls.add(path);
          await Future<void>.delayed(const Duration(milliseconds: 10));
          return null;
        },
      );
      final first = thumbnails.of(_item('first.pdf'));
      final scrolledAway = _item('gone.pdf');
      final second = thumbnails.of(scrolledAway);
      final third = thumbnails.of(_item('third.pdf'));
      thumbnails.release(scrolledAway);
      await Future.wait([first, second, third]);
      expect(calls, ['/docs/first.pdf', '/docs/third.pdf']);
      // Wanting it again later makes it after all.
      await thumbnails.of(scrolledAway);
      expect(calls.last, '/docs/gone.pdf');
    });
  });

  group('drawing', () {
    test('web pages lose their markup, scripts and styles', () {
      expect(
        htmlToPreviewText(
          '<html><head><title>T</title><style>p{color:red}</style></head>'
          '<body><h1>Hello &amp; welcome</h1><script>alert(1)</script>'
          '<p>First line<br>Second</p><!-- hidden --></body></html>',
        ),
        'Hello & welcome\nFirst line\nSecond',
      );
    });

    test('a text card has ink, and nothing to draw gives no card', () async {
      final card = (await renderTextCard('Title\n\nBody text here'))!;
      expect(card.width, 240);
      expect(card.height, greaterThan(card.width));
      expect(await _inkPixels(card), greaterThan(100));
      expect(await renderTextCard(''), isNull);
      expect(await renderTextCard('  \n \n'), isNull);
    });

    test(
      'a table card draws its grid and cells; an empty sheet none',
      () async {
        final sheet = Worksheet(
          name: 'S',
          styles: const [],
          cells: {
            cellKey(0, 0): const SheetCell(text: 'Name', kind: CellKind.text),
            cellKey(0, 1): const SheetCell(text: 'Total', kind: CellKind.text),
            cellKey(1, 0): const SheetCell(text: 'Rent', kind: CellKind.text),
            cellKey(1, 1): const SheetCell(text: '1200', kind: CellKind.text),
          },
        );
        final card = (await renderTableCard(sheet))!;
        expect(await _inkPixels(card), greaterThan(300));
        // The grid itself is drawn, rows and columns, even round two values.
        final lone = (await renderTableCard(
          Worksheet(
            name: 'L',
            styles: const [],
            cells: {
              cellKey(0, 0): const SheetCell(text: 'A', kind: CellKind.text),
              cellKey(4, 3): const SheetCell(text: 'B', kind: CellKind.text),
            },
          ),
        ))!;
        expect(await _marked(lone), greaterThan(8500));
        expect(
          await renderTableCard(
            Worksheet(name: 'E', cells: {}, styles: const []),
          ),
          isNull,
        );
      },
    );
  });

  group('real files', () {
    late Directory directory;

    setUpAll(() async {
      Pdfrx.cacheDirectoryPath = Directory.systemTemp.path;
      directory = Directory.systemTemp.createTempSync('porta-previews');
    });
    tearDownAll(() => directory.deleteSync(recursive: true));

    Future<ui.Image?> pictureOf(String source, String name) async {
      final file = File('${directory.path}/$name');
      File(source).copySync(file.path);
      final thumbnails = DocumentThumbnails();
      final image = await thumbnails.of(
        DocumentItem(
          reference: Uri.file(file.path),
          details: FileDetails(name: name, byteLength: file.lengthSync()),
        ),
      );
      return image;
    }

    for (final (source, name) in [
      ('test/fixtures/documents/sample.pdf', 'sample.pdf'),
      ('test/fixtures/office/simple.docx', 'simple.docx'),
      ('test/fixtures/office/complex.docx', 'complex.docx'),
      ('test/fixtures/office/simple.pptx', 'simple.pptx'),
      ('test/fixtures/office/complex.pptx', 'complex.pptx'),
      ('test/fixtures/office/simple.xlsx', 'simple.xlsx'),
      ('test/fixtures/office/complex.xlsx', 'complex.xlsx'),
      ('test/fixtures/documents/sample.txt', 'sample.txt'),
      ('test/fixtures/documents/sample.json', 'sample.json'),
      ('test/fixtures/documents/sample.html', 'sample.html'),
    ]) {
      test('$name gets a real picture with something drawn on it', () async {
        final image = await pictureOf(source, name);
        expect(image, isNotNull, reason: 'a picture was expected for $name');
        expect(image!.width, 240);
        expect(await _inkPixels(image), greaterThan(50));
        // Every pixel is opaque, so a page the engine left unpainted is
        // white and not see-through.
        final data = (await image.toByteData())!;
        for (var i = 3; i < data.lengthInBytes; i += 4) {
          if (data.getUint8(i) != 255) fail('$name has a see-through pixel');
        }
      });
    }

    test('a CSV gets its first cells drawn', () async {
      final file = File('${directory.path}/data.csv')
        ..writeAsStringSync('name,amount\nrent,1200\nfood,300\n');
      final image = await DocumentThumbnails().of(
        DocumentItem(
          reference: Uri.file(file.path),
          details: FileDetails(name: 'data.csv', byteLength: 30),
        ),
      );
      expect(await _inkPixels(image!), greaterThan(200));
    });

    test('a damaged or protected file has no picture and no error', () async {
      final bad = File('${directory.path}/bad.docx')
        ..writeAsBytesSync([1, 2, 3, 4]);
      final corrupt = File('${directory.path}/corrupt.pdf')
        ..writeAsBytesSync(
          File('test/fixtures/documents/corrupt.pdf').readAsBytesSync(),
        );
      final protected = File('${directory.path}/protected.pdf')
        ..writeAsBytesSync(
          File('test/fixtures/documents/protected.pdf').readAsBytesSync(),
        );
      final thumbnails = DocumentThumbnails();
      for (final file in [bad, corrupt, protected]) {
        final name = file.path.split('/').last;
        final image = await thumbnails.of(
          DocumentItem(
            reference: Uri.file(file.path),
            details: FileDetails(name: name, byteLength: file.lengthSync()),
          ),
        );
        expect(image, isNull, reason: name);
      }
    });
  });

  group('list rows', () {
    Future<List<String>> pump(
      WidgetTester tester, {
      required bool previews,
      String name = 'a.pdf',
    }) async {
      final image = (await tester.runAsync(
        () => renderTextCard('Cover page\nfirst line'),
      ))!;
      addTearDown(image.dispose);
      final asked = <String>[];
      final services = DocumentServices.inMemory(
        thumbnails: DocumentThumbnails(
          render: (path, kind, width) async {
            asked.add(path);
            return image.clone();
          },
        ),
      );
      addTearDown(services.dispose);
      await services.store.setPreviews(previews);
      await tester.pumpWidget(
        DocumentScope(
          services: services,
          child: MaterialApp(
            home: Scaffold(
              body: DocumentTile(item: _item(name), onTap: () {}),
            ),
          ),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
      return asked;
    }

    testWidgets('a row shows the document\'s own picture', (tester) async {
      final asked = await pump(tester, previews: true);
      expect(asked, ['/docs/a.pdf']);
      expect(find.byType(RawImage), findsOneWidget);
      expect(find.byIcon(DocumentFamily.pdf.icon), findsNothing);
    });

    testWidgets('a name takes one line and stands apart from its details', (
      tester,
    ) async {
      await pump(
        tester,
        previews: false,
        name:
            'a very long document name that goes on and on and on and on '
            'and on and on and on and on and on.pdf',
      );
      final name = tester.widget<Text>(find.textContaining('a very long'));
      expect(name.maxLines, 1);
      expect(name.overflow, TextOverflow.ellipsis);
      final details = tester.widget<Text>(find.textContaining('PDF'));
      expect(
        name.style!.fontWeight!.value,
        greaterThan(details.style!.fontWeight!.value),
        reason: 'the name is heavier',
      );
      expect(
        details.style!.fontSize!,
        lessThan(name.style!.fontSize!),
        reason: 'the details are smaller',
      );
      expect(
        details.style!.color!.a,
        lessThan(name.style!.color!.a),
        reason: 'the details are faded',
      );
    });

    testWidgets('a type with no picture keeps its icon', (tester) async {
      final asked = await pump(tester, previews: true, name: 'a.epub');
      expect(asked, isEmpty);
      expect(find.byType(RawImage), findsNothing);
      expect(find.byIcon(DocumentFamily.other.icon), findsOneWidget);
    });

    testWidgets('with previews switched off nothing is drawn or asked', (
      tester,
    ) async {
      final asked = await pump(tester, previews: false);
      expect(asked, isEmpty);
      expect(find.byType(RawImage), findsNothing);
      expect(find.byIcon(DocumentFamily.pdf.icon), findsOneWidget);
    });
  });
}
