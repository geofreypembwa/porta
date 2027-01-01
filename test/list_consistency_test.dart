import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/features/audio/data/json_file.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/library/browse_preferences.dart';
import 'package:porta/features/library/folder_browser.dart';
import 'package:porta/features/library/library_view.dart';
import 'package:porta/features/library/local_library.dart';
import 'package:porta/shared/list_notice.dart';

void main() {
  /// The app's sources, without the areas that keep their own design.
  Iterable<File> sources() =>
      Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((file) => file.path.endsWith('.dart'))
          .where((file) => !file.path.contains('features/gallery/'));

  test('no section words its own grid button or empty view', () {
    final own = RegExp(
      "'(Grid view|List view)'|as a (grid|list)'|class _?\\w*Empty\\w* extends"
      "|'Show as (grid|list)'",
    );
    final found = [
      for (final file in sources())
        if (!file.path.endsWith('shared/grid_toggle.dart'))
          for (final match in own.allMatches(file.readAsStringSync()))
            '${file.path}: ${match[0]}',
    ];
    // Audio's tabs need their notice inside a sliver list, built on ListNotice.
    expect(found, [
      'lib/features/audio/presentation/audio_workspace.dart: '
          'class _Empty extends',
    ]);
  });

  testWidgets('a list of files remembers grid or list', (tester) async {
    addTearDown(BrowsePreferences.shared.reset);
    Widget view() => MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: LibraryView(
            key: UniqueKey(),
            files: [
              LibraryFile(
                Uri.file('/a/one.txt'),
                const FileDetails(name: 'one.txt'),
              ),
            ],
            onOpen: (_) {},
            onMenu: (_) {},
            emptyMessage: 'Nothing.',
          ),
        ),
      ),
    );
    await tester.pumpWidget(view());
    await tester.tap(find.byTooltip('Show as grid'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(view());
    expect(find.byTooltip('Show as list'), findsOneWidget);
    expect(BrowsePreferences.shared.grid, isFalse);
  });

  testWidgets('each list of files keeps its own sort', (tester) async {
    addTearDown(BrowsePreferences.shared.reset);
    Widget view(String list) => MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: LibraryView(
            key: UniqueKey(),
            list: list,
            files: [
              LibraryFile(
                Uri.file('/a/one.txt'),
                const FileDetails(name: 'one.txt'),
              ),
            ],
            onOpen: (_) {},
            onMenu: (_) {},
            emptyMessage: 'Nothing.',
          ),
        ),
      ),
    );
    await tester.pumpWidget(view('favorites'));
    await tester.tap(find.byTooltip(RegExp('^Sort:')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Name'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(BrowsePreferences.shared.orderFor('favorites')?.$1, 'name');
    expect(BrowsePreferences.shared.orderFor('recent'), isNull);
    await tester.pumpWidget(view('recent'));
    expect(find.byTooltip(RegExp('^Sort: Name')), findsNothing);
  });

  testWidgets('a list of files has Sort, View and Select in that order', (
    tester,
  ) async {
    addTearDown(BrowsePreferences.shared.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: LibraryView(
              files: [
                LibraryFile(
                  Uri.file('/a/one.txt'),
                  const FileDetails(name: 'one.txt'),
                ),
              ],
              onOpen: (_) {},
              onMenu: (_) {},
              onBatch: (_) async => false,
              emptyMessage: 'Nothing.',
            ),
          ),
        ),
      ),
    );
    double left(String tooltip) =>
        tester.getTopLeft(find.byTooltip(RegExp(tooltip))).dx;
    expect(left('^Sort:'), lessThan(left('^Show as grid')));
    expect(left('^Show as grid'), lessThan(left('^Select files')));
  });

  test('the list or grid choice is saved to disk', () async {
    final folder = await Directory.systemTemp.createTemp('porta-view');
    addTearDown(() => folder.delete(recursive: true));
    JsonFile file() =>
        JsonFile(() async => File('${folder.path}/view.json'), maxBytes: 4096);
    await BrowsePreferences(file()).update(listGrid: true);
    final reopened = BrowsePreferences(file());
    await reopened.load();
    expect(reopened.listGrid, isTrue);
    expect(reopened.grid, isFalse);
  });

  testWidgets('pulling a folder down reads it again', (tester) async {
    final names = <String>[];
    BrowserEntry entry(String name, {bool directory = false}) => BrowserEntry(
      LibraryFile(Uri.file('/folder/$name'), FileDetails(name: name)),
      directory: directory,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: BrowserFolderPage(
          path: [entry('folder', directory: true)],
          open: (_) async {},
          onBatch: (_) async => true,
          list: (_) async => [for (final name in names) entry(name)],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(ListNotice), findsOneWidget);

    names.add('new.txt');
    await tester.fling(find.byType(ListNotice), const Offset(0, 400), 1000);
    await tester.pumpAndSettle();
    expect(find.text('new.txt'), findsOneWidget);

    names.add('newer.txt');
    await tester.fling(find.text('new.txt'), const Offset(0, 400), 1000);
    await tester.pumpAndSettle();
    expect(find.text('newer.txt'), findsOneWidget);
  });
}
