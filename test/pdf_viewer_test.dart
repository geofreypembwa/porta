import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/files/file_router.dart';
import 'package:porta/features/pdf/pdf_screen.dart';

import 'support/test_file_access.dart';

const _fixtures = 'test/fixtures/documents';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    Pdfrx.cacheDirectoryPath = Directory.systemTemp.path;
  });

  test(
    'a real PDF signature takes precedence over extension and MIME',
    () async {
      final route = await routeFile(
        const SelectedFile(
          details: FileDetails(name: 'renamed.png', mimeType: 'image/png'),
          access: LocalFileAccess('$_fixtures/sample.pdf'),
        ),
      );
      expect(route, isA<PdfRoute>());
      expect(
        await routeFile(memorySelection('broken.pdf', 'not PDF'.codeUnits)),
        isA<MetadataRoute>().having(
          (route) => route.issue,
          'issue',
          FileIssue.invalidPdf,
        ),
      );
      expect(
        await routeFile(memorySelection('empty.pdf', [])),
        isA<MetadataRoute>().having(
          (route) => route.issue,
          'issue',
          FileIssue.empty,
        ),
      );
    },
  );

  test('PDFium renders real page pixels and extracts local text', () async {
    await pdfrxFlutterInitialize();
    final document = await PdfDocument.openFile('$_fixtures/sample.pdf');
    try {
      expect(document.pages, hasLength(2));
      final page = document.pages[1];
      expect(
        (await page.loadText())?.fullText,
        contains('Orchid search phrase'),
      );
      final raster = await page.render(
        width: 320,
        height: 420,
        fullWidth: 320,
        fullHeight: 420,
      );
      expect(raster, isNotNull);
      try {
        final pixels = raster!.pixels;
        var colored = 0;
        for (var index = 0; index < pixels.length; index += 4) {
          if (pixels[index] > pixels[index + 2] + 35) colored++;
        }
        expect(colored, greaterThan(100));
      } finally {
        raster?.dispose();
      }
    } finally {
      await document.dispose();
    }
  });

  test(
    'PDFium rejects corrupt bytes and requires the supplied password',
    () async {
      await pdfrxFlutterInitialize();
      await expectLater(
        PdfDocument.openFile('$_fixtures/corrupt.pdf'),
        throwsA(isA<PdfException>()),
      );
      await expectLater(
        PdfDocument.openFile('$_fixtures/protected.pdf'),
        throwsA(isA<PdfPasswordException>()),
      );
      final document = await PdfDocument.openFile(
        '$_fixtures/protected.pdf',
        passwordProvider: createSimplePasswordProvider('porta-test'),
      );
      try {
        expect(document.pages, hasLength(2));
        expect(document.permissions, isNotNull);
        expect(document.permissions!.permissions & 0x10, 0);
      } finally {
        await document.dispose();
      }
    },
  );

  testWidgets('PDF viewer navigates, searches, fits, and releases its lease', (
    tester,
  ) async {
    final access = _LeaseAccess('$_fixtures/sample.pdf');
    await tester.pumpWidget(
      MaterialApp(home: PdfScreen(file: _selected(access))),
    );
    await _waitFor(tester, find.text('Page 1 of 2'));
    await tester.tap(find.byTooltip('Next page'));
    await tester.pumpAndSettle();
    expect(find.text('Page 2 of 2'), findsOneWidget);
    for (final control in ['Fit to width', 'Fit to page', 'Zoom in']) {
      await tester.tap(find.byTooltip(control));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.byTooltip('Search PDF'));
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'Orchid');
    await _waitFor(tester, find.text('1 of 1'));
    await tester.pumpWidget(const SizedBox());
    await _waitForRelease(tester, access);
  });

  testWidgets(
    'protected PDF asks for a password and keeps text controls disabled',
    (tester) async {
      final access = _LeaseAccess('$_fixtures/protected.pdf');
      await tester.pumpWidget(
        MaterialApp(home: PdfScreen(file: _selected(access))),
      );
      await _waitFor(tester, find.text('Enter PDF password'));
      await tester.enterText(find.byType(TextField), 'porta-test');
      await tester.tap(find.text('Unlock'));
      await _waitFor(tester, find.text('Page 1 of 2'));
      expect(find.byTooltip('Search PDF'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await _waitForRelease(tester, access);
    },
  );

  testWidgets('corrupt PDF shows a useful failure and releases its lease', (
    tester,
  ) async {
    final access = _LeaseAccess('$_fixtures/corrupt.pdf');
    await tester.pumpWidget(
      MaterialApp(home: PdfScreen(file: _selected(access))),
    );
    await _waitFor(tester, find.textContaining('may be damaged'));
    await _waitForRelease(tester, access);
  });
}

SelectedFile _selected(LocalFileAccess access) => SelectedFile(
  details: const FileDetails(name: 'test.pdf'),
  access: access,
);

Future<void> _waitFor(WidgetTester tester, Finder finder) async {
  for (var attempt = 0; attempt < 80; attempt++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 35)),
    );
    await tester.pump(const Duration(milliseconds: 50));
    if (finder.evaluate().isNotEmpty) return;
  }
  expect(finder, findsOneWidget);
}

Future<void> _waitForRelease(WidgetTester tester, _LeaseAccess access) async {
  for (
    var attempt = 0;
    attempt < 80 && !access.released.isCompleted;
    attempt++
  ) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 35)),
    );
    await tester.pump();
  }
  expect(access.released.isCompleted, isTrue);
  // pdfrx checks for an unmounted viewer after its progressive-load delay.
  await tester.pump(const Duration(milliseconds: 120));
}

class _LeaseAccess extends LocalFileAccess {
  _LeaseAccess(super.path);

  final released = Completer<void>();

  @override
  Future<DocumentPathLease> openDocumentPath() async {
    final source = await super.openDocumentPath();
    return DocumentPathLease(
      source.path,
      release: () async => released.complete(),
    );
  }
}
