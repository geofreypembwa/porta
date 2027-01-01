import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/app/porta_app.dart';
import 'package:porta/features/documents/document_services.dart';
import 'package:porta/features/documents/presentation/document_explore.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/library/local_library.dart';
import 'package:porta/shared/cover_card.dart';

void main() {
  Future<DocumentServices> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final documents = DocumentServices.inMemory();
    final library = LocalLibrary();
    for (final reference in [
      Uri.file('/docs/alpha.txt'),
      Uri.file('/docs/Work/beta.txt'),
      Uri.file('/docs/Work/Old/gamma.txt'),
      Uri.file('/docs/Trips/delta.txt'),
      Uri.parse('content://picker/loose.txt'),
    ]) {
      await library.toggleFavorite(
        LibraryFile(
          reference,
          FileDetails(name: reference.pathSegments.last, byteLength: 10),
        ),
      );
    }
    await tester.pumpWidget(
      PortaApp(
        pickFile: () async => null,
        library: library,
        documents: documents,
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Documents').first);
    await tester.tap(find.text('Documents').first);
    await tester.pumpAndSettle();
    await documents.loadedLibrary!.reload();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Explore'));
    await tester.pumpAndSettle();
    return documents;
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> search(WidgetTester tester, String query) async {
    await tester.enterText(find.byType(TextField), query);
    await tester.pumpAndSettle();
  }

  Future<void> back(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
  }

  testWidgets('the start lists all, storage and documents without a folder', (
    tester,
  ) async {
    await open(tester);
    expect(find.text('All documents'), findsOneWidget);
    expect(find.text('5 files'), findsOneWidget);
    expect(find.textContaining('4 documents ·'), findsOneWidget);
    // All documents and Saved in PORTA; a folder card has no arrow.
    expect(find.byIcon(Icons.chevron_right), findsNWidgets(2));
    expect(
      find.text('1 file opened or saved without a folder'),
      findsOneWidget,
    );

    await tap(tester, find.text('Saved in PORTA'));
    expect(find.text('loose.txt'), findsOneWidget);
    expect(find.text('alpha.txt'), findsNothing);
  });

  testWidgets('All documents lists and searches everything, Back returns', (
    tester,
  ) async {
    final documents = await open(tester);
    await tap(tester, find.text('All documents'));
    expect(documents.exploreFolder, allDocumentsKey);
    expect(find.text('5 documents'), findsOneWidget);
    await search(tester, 'gamma');
    expect(find.text('gamma.txt'), findsOneWidget);
    expect(find.text('alpha.txt'), findsNothing);
    await back(tester);
    expect(documents.exploreFolder, isNull);
    expect(documents.workspace, DocumentWorkspace.explore);
  });

  testWidgets('a folder search covers subfolders and can widen', (
    tester,
  ) async {
    final documents = await open(tester);
    await tap(tester, find.textContaining('4 documents ·'));
    await tap(tester, find.widgetWithText(ListTile, 'Work'));
    expect(find.text('1 folder · 1 document'), findsOneWidget);
    expect(find.text('gamma.txt'), findsNothing);

    await search(tester, 'a');
    expect(find.text('beta.txt'), findsOneWidget);
    expect(find.text('gamma.txt'), findsOneWidget);
    expect(find.text('alpha.txt'), findsNothing);
    expect(
      find.widgetWithText(ListTile, 'Old'),
      findsNothing,
      reason: 'subfolders make way for results',
    );

    await tap(tester, find.widgetWithText(FilterChip, 'All documents'));
    expect(find.text('alpha.txt'), findsOneWidget);
    expect(find.text('delta.txt'), findsOneWidget);

    // Another folder starts without the search.
    await back(tester);
    expect(documents.exploreFolder, endsWith('docs'));
    expect(find.byType(FilterChip), findsNothing);
    expect(find.text('2 folders · 1 document'), findsOneWidget);
    expect(
      tester.widget<EditableText>(find.byType(EditableText)).controller.text,
      isEmpty,
    );
  });

  testWidgets('subfolders can be shown as a list or a grid', (tester) async {
    final documents = await open(tester);
    await tap(tester, find.textContaining('4 documents ·'));
    expect(find.widgetWithText(ListTile, 'Work'), findsOneWidget);
    await tap(tester, find.byTooltip('Show folders as grid'));
    expect(find.widgetWithText(ListTile, 'Work'), findsNothing);
    expect(find.widgetWithText(CoverCard, 'Work'), findsOneWidget);
    expect(find.textContaining('2 files'), findsOneWidget);
    await tap(tester, find.widgetWithText(CoverCard, 'Work'));
    expect(documents.exploreFolder, endsWith('Work'));
    await tap(tester, find.byTooltip('Show folders as list'));
    expect(find.widgetWithText(ListTile, 'Old'), findsOneWidget);
  });
}
