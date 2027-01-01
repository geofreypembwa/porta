import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/features/audio/data/audio_store.dart';
import 'package:porta/features/audio/presentation/album_screens.dart';
import 'package:porta/features/audio/presentation/artist_genre_screens.dart';
import 'package:porta/features/audio/presentation/track_list_view.dart';
import 'package:porta/features/documents/presentation/document_list_view.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/images/images_workspace.dart';
import 'package:porta/features/library/browse_preferences.dart';
import 'package:porta/features/library/folder_browser.dart';
import 'package:porta/features/library/local_library.dart';
import 'package:porta/features/video/presentation/video_list_view.dart';
import 'package:porta/shared/selection_bar.dart';
import 'package:porta/shared/sort_sheet.dart';

/// Sorting and selecting look and work the same in every section (ADR-010).
void main() {
  test('one name for the same order everywhere', () {
    const orders = <List<SortChoice>>[
      TrackSort.values,
      VideoSort.values,
      DocumentSort.values,
      ImageSort.values,
      AlbumSort.values,
      GroupSort.values,
    ];
    final labels = {
      for (final list in orders)
        for (final order in list) order.label,
    };
    for (final old in [
      'Filename',
      'File size',
      'Format',
      'File format',
      'Type',
      'Album name',
      'Track count',
    ]) {
      expect(labels, isNot(contains(old)));
    }
    expect(TrackSort.size.label, DocumentSort.size.label);
    expect(VideoSort.format.label, DocumentSort.type.label);
    // The same order starts the same way round, too.
    final words = <String, SortWords>{};
    for (final list in orders) {
      for (final order in list) {
        expect(words.putIfAbsent(order.label, () => order.words), order.words);
      }
    }
  });

  test('what is not known comes last in both directions', () {
    for (final descending in [false, true]) {
      final sizes = <num?>[2, null, 3, 1]
        ..sort((a, b) => compareKnown(a, b, descending: descending));
      expect(sizes, descending ? [3, 2, 1, null] : [1, 2, 3, null]);
    }
  });

  test('an album order saved before it could be turned means the same', () async {
    final store = AudioStore();
    expect(savedAlbumOrder(store), (AlbumSort.name, false));
    // As it was always saved then: never descending, though newest came first.
    await store.setSort('albums', 'added', false);
    expect(savedAlbumOrder(store), (AlbumSort.added, true));
    await store.setSort('albums', 'artist', false);
    expect(savedAlbumOrder(store), (AlbumSort.artist, false));
    for (final descending in [true, false]) {
      await saveAlbumOrder(store, AlbumSort.year, descending);
      expect(savedAlbumOrder(store), (AlbumSort.year, descending));
    }
  });

  testWidgets('a file in a folder has the file menu', (tester) async {
    await BrowsePreferences.shared.reset();
    addTearDown(BrowsePreferences.shared.reset);
    final asked = <String>[];
    BrowserFolderPage.fileMenu = (_, file, _) async =>
        asked.add(file.details.name);
    addTearDown(() => BrowserFolderPage.fileMenu = null);
    BrowserEntry entry(String name, {bool folder = false}) => BrowserEntry(
      LibraryFile(Uri.file('/r/$name'), FileDetails(name: name)),
      directory: folder,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: BrowserFolderPage(
          path: [entry('Root', folder: true)],
          open: (_) async {},
          onBatch: (_) async => false,
          list: (_) async => [entry('a.txt'), entry('Sub', folder: true)],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('More options for Sub'), findsNothing);
    await tester.tap(find.byTooltip('More options for a.txt'));
    expect(asked, ['a.txt']);
    // The grid has the menu too.
    await tester.tap(find.byTooltip('Show as grid'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('More options for a.txt'));
    expect(asked, ['a.txt', 'a.txt']);
  });

  testWidgets('Browse shows boxes only while choosing, and Back ends it', (
    tester,
  ) async {
    await BrowsePreferences.shared.reset();
    addTearDown(BrowsePreferences.shared.reset);
    BrowserEntry entry(String name) => BrowserEntry(
      LibraryFile(Uri.file('/r/$name'), FileDetails(name: name)),
      directory: false,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: BrowserFolderPage(
          path: [entry('Root')],
          open: (_) async {},
          onBatch: (_) async => false,
          list: (_) async => [entry('a.txt'), entry('b.txt')],
        ),
      ),
    );
    await tester.pumpAndSettle();
    final boxes = find.byIcon(Icons.check_box_outline_blank);
    expect(boxes, findsNothing);
    await tester.tap(find.byTooltip('Select files'));
    await tester.pumpAndSettle();
    expect(find.text('0 selected'), findsOneWidget);
    expect(boxes, findsNWidgets(2));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(SelectionBar), findsNothing);
    expect(boxes, findsNothing);
  });

  testWidgets('Browse turns an order around and keeps folders first', (
    tester,
  ) async {
    await BrowsePreferences.shared.reset();
    addTearDown(BrowsePreferences.shared.reset);
    BrowserEntry entry(String name, {int? size, bool folder = false}) =>
        BrowserEntry(
          LibraryFile(
            Uri.file('/r/$name'),
            FileDetails(name: name, byteLength: size),
          ),
          directory: folder,
        );
    final root = entry('Root', folder: true);
    await tester.pumpWidget(
      MaterialApp(
        home: BrowserFolderPage(
          path: [root],
          open: (_) async {},
          onBatch: (_) async => false,
          list: (_) async => [
            entry('small.txt', size: 1),
            entry('unknown.txt'),
            entry('Folder', folder: true),
            entry('big.txt', size: 9),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    List<String> shown() {
      final names = ['small.txt', 'unknown.txt', 'Folder', 'big.txt'];
      return names..sort(
        (a, b) => tester
            .getTopLeft(find.text(a))
            .dy
            .compareTo(tester.getTopLeft(find.text(b)).dy),
      );
    }

    await tester.tap(find.byTooltip('Sort: Name, A to Z'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Size'));
    await tester.pumpAndSettle();
    expect(shown(), ['Folder', 'big.txt', 'small.txt', 'unknown.txt']);
    await tester.tap(find.text('Size'));
    await tester.pumpAndSettle();
    expect(shown(), ['Folder', 'small.txt', 'big.txt', 'unknown.txt']);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Sort: Size, Smallest first'), findsOneWidget);

    // Selecting uses the shared bar, and takes files only.
    await tester.longPress(find.text('big.txt'));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(find.text('Select'));
    await tester.pumpAndSettle();
    expect(find.byType(SelectionBar), findsOneWidget);
    await tester.tap(find.byTooltip('Select all'));
    await tester.pumpAndSettle();
    expect(find.text('3 selected'), findsOneWidget);
    await tester.tap(find.byTooltip('Select none'));
    await tester.pumpAndSettle();
    expect(find.byType(SelectionBar), findsNothing);
  });

  testWidgets('the bar fits a narrow phone with large text', (tester) async {
    tester.view
      ..physicalSize = const Size(320, 600)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(320, 600),
            textScaler: TextScaler.linear(1.3),
          ),
          child: Scaffold(
            body: SelectionBar(
              count: 100,
              allSelected: false,
              onCancel: () {},
              onToggleAll: () {},
              onActions: () {},
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('Actions').hitTestable(), findsOneWidget);
  });

  test('no screen builds its own sort menu or selection bar', () {
    final own = RegExp(
      r"PopupMenuButton<\w*Sort\??>|Text\('Sort by'\)|'Deselect all'"
      r"|tooltip: 'Cancel selection'",
    );
    final found = [
      for (final file in Directory('lib').listSync(recursive: true))
        if (file is File &&
            file.path.endsWith('.dart') &&
            !file.path.contains('/shared/') &&
            own.hasMatch(file.readAsStringSync()))
          file.path,
    ];
    expect(found, isEmpty, reason: 'use SortButton and SelectionBar');
  });
}
