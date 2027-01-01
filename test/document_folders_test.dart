import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/app/porta_app.dart';
import 'package:porta/features/device_library/device_library.dart'
    show DeviceVolume, StorageVolumeKind;
import 'package:porta/features/documents/document_services.dart';
import 'package:porta/features/documents/domain/document_item.dart';
import 'package:porta/features/documents/presentation/document_folders.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/library/local_library.dart';
import 'package:porta/features/media/folder_tree.dart';

DocumentItem _doc(String path, {String? volume}) => DocumentItem(
  reference: Uri.file(path),
  details: FileDetails(name: path.split('/').last, byteLength: 100),
  folder: path.substring(0, path.lastIndexOf('/')),
  volume: volume,
);

List<StorageFolderSection<DocumentItem>> _group(
  List<DocumentItem> items, {
  List<DeviceVolume> volumes = const [],
}) => groupMediaFoldersByStorage<DocumentItem>(
  items,
  folderOf: (item) => item.folder,
  volumeOf: (item) => item.volume,
  compareItems: (a, b) => compareMediaText(a.name, b.name),
  otherLabel: 'Document folders',
  volumes: volumes,
);

void main() {
  final volumes = [
    const DeviceVolume(
      id: '/storage/1234-5678',
      name: 'SanDisk SD card',
      removable: true,
      primary: false,
    ),
    const DeviceVolume(
      id: '/storage/emulated/0',
      name: 'Internal shared storage',
      removable: false,
      primary: true,
    ),
  ];

  group('Folders grouping for documents', () {
    test('lists Internal storage first, then the SD card, with paths', () {
      final sections = _group([
        _doc('/storage/1234-5678/Books/b.pdf', volume: 'SanDisk SD card'),
        _doc(
          '/storage/emulated/0/Documents/Work/Reports/q1.pdf',
          volume: 'Internal shared storage',
        ),
        _doc(
          '/storage/emulated/0/Download/a.docx',
          volume: 'Internal shared storage',
        ),
      ], volumes: volumes);
      expect(sections.map((s) => s.label), [
        'Internal storage',
        'SanDisk SD card',
      ]);
      expect(sections.first.kind, StorageVolumeKind.internal);
      expect(sections[1].kind, StorageVolumeKind.sdCard);
      expect(sections.first.folders.map((f) => (f.name, f.relativePath)), [
        ('Download', 'Download'),
        ('Reports', 'Documents/Work/Reports'),
      ]);
    });

    test('only folders that directly hold documents are listed', () {
      final sections = _group([
        _doc('/storage/emulated/0/Documents/Work/Reports/q1.pdf'),
      ]);
      expect(sections.single.folders.map((f) => f.name), ['Reports']);
    });

    test('documents inside a folder are in name order', () {
      final folder = _group([
        _doc('/docs/b.pdf'),
        _doc('/docs/C.pdf'),
        _doc('/docs/a.pdf'),
      ]).single.folders.single;
      expect(folder.items.map((i) => i.name), ['a.pdf', 'b.pdf', 'C.pdf']);
    });

    test('items with no folder, and no items at all, give no sections', () {
      expect(_group(const []), isEmpty);
      expect(
        _group([
          DocumentItem(
            reference: Uri.parse('content://x/1'),
            details: const FileDetails(name: 'a.pdf'),
          ),
        ]),
        isEmpty,
      );
    });

    test('a storage with no name falls back to the given label', () {
      expect(_group([_doc('/docs/a.pdf')]).single.label, 'Document folders');
    });
  });

  group('buildDocumentFolderPages', () {
    test('names clashing folders by storage and puts Saved in PORTA last', () {
      final items = [
        _doc(
          '/storage/emulated/0/Reports/a.pdf',
          volume: 'Internal shared storage',
        ),
        _doc('/storage/1234-5678/Reports/b.pdf', volume: 'SanDisk SD card'),
        DocumentItem(
          reference: Uri.parse('content://x/1'),
          details: const FileDetails(name: 'c.pdf'),
        ),
      ];
      final pages = buildDocumentFolderPages(
        _group(items, volumes: volumes),
        items,
      );
      expect(pages.map((p) => p.label), [
        'Reports (Internal storage)',
        'Reports (SanDisk SD card)',
        'Saved in PORTA',
      ]);
      expect(pages.last.key, savedDocumentsKey);
      expect(pages.last.path, isNull);
      expect(pages.first.where, 'Internal storage · Reports');
      expect(pages.first.kind, StorageVolumeKind.internal);
    });

    test('a single storage shows no storage icon', () {
      final items = [_doc('/docs/a.pdf')];
      final pages = buildDocumentFolderPages(_group(items), items);
      expect(pages.single.kind, isNull);
    });
  });

  group('Folders tab', () {
    Future<(DocumentServices, LocalLibrary)> open(
      WidgetTester tester,
      List<Uri> files,
    ) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final documents = DocumentServices.inMemory();
      final library = LocalLibrary();
      for (final uri in files) {
        await library.toggleFavorite(
          LibraryFile(
            uri,
            FileDetails(name: uri.pathSegments.last, byteLength: 1200),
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
      await tester.ensureVisible(find.widgetWithText(Tab, 'Folders'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(Tab, 'Folders'));
      await tester.pumpAndSettle();
      return (documents, library);
    }

    final files = [
      Uri.file('/docs/Work/Reports/q1.pdf'),
      Uri.file('/docs/Work/Reports/q2.pdf'),
      Uri.file('/docs/Home/bill.docx'),
    ];

    testWidgets('lists each folder that holds documents, with counts', (
      tester,
    ) async {
      await open(tester, files);
      expect(find.text('Document folders'), findsOneWidget);
      expect(find.text('2 folders'), findsOneWidget);
      expect(find.text('Home'), findsOneWidget);
      expect(find.text('1 document · 1.2 KB'), findsOneWidget);
      expect(find.text('Reports'), findsOneWidget);
      expect(find.text('2 documents · 2.3 KB'), findsOneWidget);
      // Names that differ need no path, and a card has no arrow.
      expect(find.text('Work/Reports'), findsNothing);
      expect(find.byIcon(Icons.chevron_right), findsNothing);
    });

    testWidgets('folders with one name say where each is', (tester) async {
      await open(tester, [
        Uri.file('/docs/Work/Reports/q1.pdf'),
        Uri.file('/docs/Home/Reports/bill.docx'),
      ]);
      expect(find.text('Work/Reports'), findsOneWidget);
      expect(find.text('Home/Reports'), findsOneWidget);
    });

    testWidgets('a folder opens a pager that sweeps to the others', (
      tester,
    ) async {
      await open(tester, files);
      await tester.tap(find.text('Reports'));
      await tester.pumpAndSettle();
      // The pager is a screen of its own, with every folder as a tab.
      expect(find.widgetWithText(AppBar, 'Folders'), findsOneWidget);
      expect(find.widgetWithText(Tab, 'Home'), findsOneWidget);
      expect(find.widgetWithText(Tab, 'Reports'), findsOneWidget);
      expect(find.text('q1.pdf'), findsOneWidget);
      expect(find.text('bill.docx'), findsNothing);
      expect(find.text('Document folders · Work/Reports'), findsOneWidget);

      await tester.tap(find.widgetWithText(Tab, 'Home'));
      await tester.pumpAndSettle();
      expect(find.text('bill.docx'), findsOneWidget);
      expect(find.text('q1.pdf'), findsNothing);

      // Back returns to the Folders tab.
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('2 folders'), findsOneWidget);
    });

    testWidgets('Show in Explore opens the folder in Explore', (tester) async {
      final (documents, _) = await open(tester, files);
      await tester.tap(find.text('Reports'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Show in Explore'));
      await tester.pumpAndSettle();
      expect(documents.workspace, DocumentWorkspace.explore);
      expect(documents.exploreFolder, '/docs/Work/Reports');
      expect(find.widgetWithText(AppBar, 'Folders'), findsNothing);
    });

    testWidgets('follows the library when documents are added', (tester) async {
      final (documents, library) = await open(tester, files);
      expect(find.text('2 folders'), findsOneWidget);
      await library.toggleFavorite(
        LibraryFile(
          Uri.file('/docs/Archive/old.pdf'),
          const FileDetails(name: 'old.pdf', byteLength: 10),
        ),
      );
      await documents.loadedLibrary!.reload();
      await tester.pumpAndSettle();
      expect(find.text('3 folders'), findsOneWidget);
      expect(find.text('Archive'), findsOneWidget);
    });

    testWidgets('documents kept only in PORTA have a page of their own', (
      tester,
    ) async {
      await open(tester, [
        ...files,
        Uri.parse('content://provider/9/memo.pdf'),
      ]);
      expect(find.text('Saved documents'), findsOneWidget);
      await tester.tap(find.text('Saved documents'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(Tab, 'Saved in PORTA'), findsOneWidget);
      expect(find.text('memo.pdf'), findsOneWidget);
      // There is no folder to show in Explore for these.
      final explore = tester.widget<IconButton>(
        find.widgetWithIcon(IconButton, Icons.travel_explore_outlined),
      );
      expect(explore.onPressed, isNull);
    });

    testWidgets('with no documents it says there are no folders yet', (
      tester,
    ) async {
      await open(tester, const []);
      expect(find.text('No document folders found yet.'), findsOneWidget);
    });
  });
}
