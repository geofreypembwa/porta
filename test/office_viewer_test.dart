import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:office_viewer/office_viewer.dart' show OfficeDocumentView;
import 'package:porta/app/porta_app.dart';
import 'package:porta/features/documents/document_services.dart';
import 'package:porta/features/documents/domain/document_item.dart';
import 'package:porta/features/documents/reading_tracker.dart';
import 'package:porta/features/documents/spreadsheet/spreadsheet_grid.dart';
import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/files/file_details.dart';

import 'support/test_file_access.dart';

Future<void> _waitFor(WidgetTester tester, Finder finder) async {
  for (var attempt = 0; attempt < 120; attempt++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump(const Duration(milliseconds: 30));
    if (finder.evaluate().isNotEmpty) return;
  }
  expect(finder, findsOneWidget);
}

void main() {
  testWidgets(
    'shows worksheets, saved results and missing results, and returns home',
    (tester) async {
      tester.view.physicalSize = const Size(390, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final bytes = File('test/fixtures/office/complex.xlsx').readAsBytesSync();
      await tester.pumpWidget(
        PortaApp(
          pickFile: () async => memorySelection('field-report.xlsx', bytes),
        ),
      );
      await tester.tap(find.text('Open a file'));
      await _waitFor(tester, find.byType(SpreadsheetGrid));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(ChoiceChip, 'Overview'), findsOneWidget);
      expect(find.widgetWithText(ChoiceChip, 'Details'), findsOneWidget);
      expect(find.text('Porta Field Report Excel'), findsOneWidget);

      Future<void> goTo(String cell) async {
        await tester.tap(find.byTooltip('Go to cell'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), cell);
        await tester.tap(find.text('Go'));
        await tester.pumpAndSettle();
      }

      await goTo('B6');
      expect(find.text('21'), findsOneWidget);
      expect(find.text('=SUM(B2:B3) · last saved result'), findsOneWidget);
      await goTo('B7');
      expect(find.text('No saved result'), findsOneWidget);
      expect(find.text('=B6*2 · last saved result'), findsOneWidget);

      await tester.tap(find.widgetWithText(ChoiceChip, 'Details'));
      await _waitFor(tester, find.text('Details record'));
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(find.text('Open a file'), findsOneWidget);
      expect(find.text('File information'), findsNothing);
    },
  );

  testWidgets('navigates real slides and resets zoom to fit', (tester) async {
    final bytes = File('test/fixtures/office/complex.pptx').readAsBytesSync();
    await tester.pumpWidget(
      PortaApp(pickFile: () async => memorySelection('slides.pptx', bytes)),
    );
    await tester.tap(find.text('Open a file'));
    await _waitFor(tester, find.byType(OfficeDocumentView));
    await tester.pumpAndSettle();
    expect(find.text('Slide 1 of 2'), findsOneWidget);
    await tester.tap(find.byTooltip('More options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Zoom in'));
    await tester.pumpAndSettle();
    final controller = tester
        .widget<OfficeDocumentView>(find.byType(OfficeDocumentView))
        .controller;
    expect(controller.zoom, greaterThan(1));
    await tester.tap(find.byTooltip('More options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Fit slide'));
    await tester.pumpAndSettle();
    expect(controller.zoom, 1);
    await tester.tap(find.byTooltip('Next slide'));
    await tester.pumpAndSettle();
    expect(find.text('Slide 2 of 2'), findsOneWidget);
    await tester.tap(find.byTooltip('Previous slide'));
    await tester.pumpAndSettle();
    expect(find.text('Slide 1 of 2'), findsOneWidget);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(controller.handle, isNull);
  });

  testWidgets(
    'shows a corrupt-file explanation and permits another selection',
    (tester) async {
      await tester.pumpWidget(
        PortaApp(
          pickFile: () async =>
              memorySelection('damaged.docx', [0x50, 0x4b, 3, 4]),
        ),
      );
      await tester.tap(find.text('Open a file'));
      await _waitFor(tester, find.textContaining('not a readable DOCX'));
      expect(find.byType(OfficeDocumentView), findsNothing);
      // It is explained on the file's own screen; Back returns to Home.
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Open a file'), findsOneWidget);
      await tester.tap(find.text('Open a file'));
      await _waitFor(tester, find.textContaining('not a readable DOCX'));
    },
  );

  testWidgets(
    'tracks slide reading position and bookmarks for referenced Office files',
    (tester) async {
      final documents = DocumentServices.inMemory();
      final bytes = File('test/fixtures/office/complex.pptx').readAsBytesSync();
      final ref = Uri.file('/docs/slides.pptx');
      await tester.pumpWidget(
        PortaApp(
          documents: documents,
          pickFile: () async => SelectedFile(
            details: FileDetails(name: 'slides.pptx', byteLength: bytes.length),
            access: TestFileAccess(Uint8List.fromList(bytes)),
            reference: ref,
          ),
        ),
      );
      await tester.tap(find.text('Open a file'));
      await _waitFor(tester, find.byType(OfficeDocumentView));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Next slide'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Bookmark this slide'));
      await tester.pumpAndSettle();
      expect(documents.store.bookmarks(ref).single.index, 1);
      expect(documents.store.bookmarks(ref).single.unit, PositionUnit.slide);

      // Having only just arrived on this slide is not reading it yet.
      expect(documents.store.position(ref), isNull);
      await tester.pump(
        ReadingTracker.defaultDwell + const Duration(seconds: 1),
      );
      await tester.pumpAndSettle();
      final saved = documents.store.position(ref);
      expect(saved, isNotNull);
      expect(saved!.unit, PositionUnit.slide);
      expect(saved.index, 1);
      expect(saved.total, 2);

      // The bars have left by now, so the phone's Back is used.
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(OfficeDocumentView), findsNothing);
      expect(
        documents.store.position(ref)!.index,
        1,
        reason: 'leaving keeps the place that was held',
      );
    },
  );
}
