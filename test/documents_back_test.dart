import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/app/porta_app.dart';
import 'package:porta/features/documents/document_services.dart';
import 'package:porta/features/documents/presentation/documents_workspace.dart';
import 'package:porta/features/library/local_library.dart';

void main() {
  Future<DocumentServices> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final documents = DocumentServices.inMemory();
    await tester.pumpWidget(
      PortaApp(
        pickFile: () async => null,
        library: LocalLibrary(),
        documents: documents,
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Documents').first);
    await tester.tap(find.text('Documents').first);
    await tester.pumpAndSettle();
    return documents;
  }

  Future<void> goTo(WidgetTester tester, String tab) async {
    await tester.ensureVisible(find.widgetWithText(Tab, tab));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(Tab, tab));
    await tester.pumpAndSettle();
  }

  testWidgets('Back from a type tab goes to All, then leaves Documents', (
    tester,
  ) async {
    final documents = await open(tester);
    expect(documents.libraryTab, 0);
    await goTo(tester, 'Slides');
    expect(documents.libraryTab, isNot(0));

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(DocumentsWorkspaceScreen), findsOneWidget);
    expect(documents.libraryTab, 0, reason: 'Back went to the All tab');

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(
      find.byType(DocumentsWorkspaceScreen),
      findsNothing,
      reason: 'a second Back leaves Documents',
    );
  });

  testWidgets('Back from the Folders tab also goes to All first', (
    tester,
  ) async {
    final documents = await open(tester);
    await goTo(tester, 'Folders');
    expect(documents.libraryTab, isNot(0));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(DocumentsWorkspaceScreen), findsOneWidget);
    expect(documents.libraryTab, 0);
  });

  testWidgets('Back on All leaves Documents at once', (tester) async {
    await open(tester);
    expect(find.byType(DocumentsWorkspaceScreen), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(DocumentsWorkspaceScreen), findsNothing);
  });

  testWidgets('Back in Explore goes to Library first, then through its tabs', (
    tester,
  ) async {
    final documents = await open(tester);
    await goTo(tester, 'Slides');
    await tester.tap(find.text('Explore'));
    await tester.pumpAndSettle();
    expect(documents.workspace, DocumentWorkspace.explore);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(DocumentsWorkspaceScreen), findsOneWidget);
    expect(documents.workspace, DocumentWorkspace.library);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(DocumentsWorkspaceScreen), findsOneWidget);
    expect(documents.libraryTab, 0, reason: 'Slides goes back to All');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(DocumentsWorkspaceScreen), findsNothing);
  });

  testWidgets('a new visit to Documents starts on Library, not Explore', (
    tester,
  ) async {
    final documents = await open(tester);
    await tester.tap(find.text('Explore'));
    await tester.pumpAndSettle();
    expect(documents.workspace, DocumentWorkspace.explore);
    // Closed from outside, as the app does when it switches screens.
    Navigator.of(tester.element(find.byType(DocumentsWorkspaceScreen))).pop();
    await tester.pumpAndSettle();
    expect(find.byType(DocumentsWorkspaceScreen), findsNothing);
    expect(documents.workspace, DocumentWorkspace.library);
  });
}
