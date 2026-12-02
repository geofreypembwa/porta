import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/app/porta_app.dart';
import 'package:porta/features/documents/document_screen.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/library/folder_browser.dart';
import 'package:porta/features/library/local_library.dart';
import 'package:porta/features/library/library_view.dart';

import 'support/test_file_access.dart';

LibraryFile file(String name) =>
    LibraryFile(Uri.file('/fixtures/$name'), FileDetails(name: name));

void main() {
  testWidgets('shared storage follows Android permission on start and resume', (
    tester,
  ) async {
    const channel = MethodChannel('porta/file_picker');
    final messenger = tester.binding.defaultBinaryMessenger;
    var permission = 'limited';
    var settingsRequests = 0;
    var sharedRequests = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'sharedStorageStatus':
          return permission;
        case 'sharedStorageSettings':
          settingsRequests++;
          return null;
        case 'storageVolumes':
          return [
            {'name': 'Mounted device', 'id': 'primary'},
          ];
        case 'listRoots':
          return [
            {
              'uri': 'content://provider/tree/test',
              'name': 'Saved folder',
              'directory': true,
            },
          ];
        case 'sharedStorageRoots':
          sharedRequests++;
          return [
            {
              'uri': 'file:///storage/test',
              'name': 'Shared device',
              'directory': true,
            },
            {
              'uri': 'file:///storage/card',
              'name': 'Test card',
              'directory': true,
              'removable': true,
              'readOnly': true,
            },
          ];
      }
      throw StateError(call.method);
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    Widget app(Key key) => MaterialApp(
      key: key,
      home: AndroidStorageLocations(
        open: (_) async {},
        onBatch: (_) async => false,
      ),
    );
    await tester.pumpWidget(app(const ValueKey(1)));
    await tester.pumpAndSettle();
    expect(find.text('Open storage settings'), findsOneWidget);
    expect(find.text('Saved folder'), findsOneWidget);
    expect(find.text('Shared device'), findsNothing);
    expect(settingsRequests, 0);
    expect(sharedRequests, 0);

    await tester.tap(find.text('Open storage settings'));
    await tester.pumpAndSettle();
    expect(settingsRequests, 1);
    expect(sharedRequests, 0);

    Future<void> resume() async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
    }

    permission = 'granted';
    await resume();
    expect(find.text('Shared device'), findsOneWidget);
    expect(find.text('Test card'), findsOneWidget);
    expect(find.text('Read-only volume'), findsOneWidget);
    expect(find.text('Saved folder'), findsOneWidget);

    await tester.pumpWidget(app(const ValueKey(2)));
    await tester.pumpAndSettle();
    expect(find.text('Shared device'), findsOneWidget);

    permission = 'limited';
    await resume();
    expect(find.text('Shared device'), findsNothing);
    expect(find.text('Test card'), findsNothing);
    expect(find.text('Saved folder'), findsOneWidget);
    expect(find.text('Grant folder access'), findsOneWidget);
    expect(settingsRequests, 1);

    permission = 'unavailable';
    await resume();
    expect(find.text('Open storage settings'), findsNothing);
    expect(find.text('Grant folder access'), findsOneWidget);
  });

  testWidgets(
    'system Back returns from Settings through More and Browse to Home',
    (tester) async {
      await tester.pumpWidget(PortaApp(pickFile: () async => null));
      await tester.tap(find.text('Browse'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('More'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Settings').last);
      await tester.pump();
      await tester.tap(find.text('Settings').last);
      await tester.pumpAndSettle();
      expect(find.text('Appearance'), findsOneWidget);

      // Back leaves Settings, then More, then Browse, then Home.
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Appearance'), findsNothing);
      expect(find.text('Favorites'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Select multiple files'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(
        find.textContaining('In focus.', findRichText: true),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'nested browser keeps its folder and dismisses selection before Back',
    (tester) async {
      final root = BrowserEntry(file('Root'), directory: true);
      final child = BrowserEntry(file('Child'), directory: true);
      final first = BrowserEntry(file('First.txt'));
      final second = BrowserEntry(file('Second.txt'));
      final batches = <List<LibraryFile>>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                child: const Text('Browse test folder'),
                onPressed: () {
                  Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) => BrowserFolderPage(
                        path: [root],
                        list: (entry) async =>
                            entry == root ? [child] : [first, second],
                        open: (file) => Navigator.of(context).push<void>(
                          MaterialPageRoute(
                            builder: (_) => Scaffold(
                              appBar: AppBar(
                                title: Text('Viewing ${file.details.name}'),
                              ),
                            ),
                          ),
                        ),
                        onBatch: (files) async {
                          batches.add(files);
                          return false;
                        },
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Browse test folder'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Child'));
      await tester.pumpAndSettle();
      expect(find.text('Root / Child'), findsOneWidget);
      await tester.tap(find.text('First.txt'));
      await tester.pumpAndSettle();
      expect(find.text('Viewing First.txt'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Root / Child'), findsOneWidget);

      await tester.longPress(find.text('First.txt'));
      await tester.pumpAndSettle();
      expect(find.text('1 selected'), findsOneWidget);
      await tester.tap(find.text('Second.txt'));
      await tester.pumpAndSettle();
      expect(find.text('2 selected'), findsOneWidget);
      await tester.tap(find.text('Select all'));
      await tester.pumpAndSettle();
      expect(find.text('2 selected'), findsOneWidget);
      await tester.tap(find.text('Actions'));
      await tester.pumpAndSettle();
      expect(batches.single.map((item) => item.details.name), [
        'First.txt',
        'Second.txt',
      ]);
      expect(find.text('2 selected'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Root / Child'), findsOneWidget);
      expect(find.text('2 selected'), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Root / Child'), findsNothing);
      expect(find.text('Child'), findsOneWidget);
    },
  );

  testWidgets('a revoked folder explains the loss of access and can retry', (
    tester,
  ) async {
    final root = BrowserEntry(file('Authorized folder'), directory: true);
    var access = false;
    await tester.pumpWidget(
      MaterialApp(
        home: BrowserFolderPage(
          path: [root],
          list: (_) async {
            if (!access) throw StateError('Provider revoked access');
            return [BrowserEntry(file('Recovered.txt'))];
          },
          open: (_) async {},
          onBatch: (_) async => false,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('If access was removed'), findsOneWidget);
    access = true;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('Recovered.txt'), findsOneWidget);
  });

  testWidgets(
    'saved file list selects by long press and applies the selected records',
    (tester) async {
      final selected = <LibraryFile>[];
      final opened = <LibraryFile>[];
      final first = file('Named first.txt');
      final second = file('Named second.txt');
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: LibraryView(
                files: [first, second],
                onOpen: opened.add,
                onMenu: (_) {},
                emptyMessage: 'No files',
                filter: false,
                search: false,
                onBatch: (files) async {
                  selected.addAll(files);
                  return true;
                },
              ),
            ),
          ),
        ),
      );
      await tester.longPress(find.text(first.details.name));
      await tester.pumpAndSettle();
      expect(find.text('1 selected'), findsOneWidget);
      await tester.tap(find.text(second.details.name));
      await tester.pumpAndSettle();
      expect(opened, isEmpty);
      expect(find.text('2 selected'), findsOneWidget);
      await tester.tap(find.text('Actions'));
      await tester.pumpAndSettle();
      expect(selected, [first, second]);
      expect(find.text('2 selected'), findsNothing);
      await tester.tap(find.text(first.details.name));
      expect(opened.single, first);
    },
  );

  testWidgets('external file opens once and Back returns safely to the shell', (
    tester,
  ) async {
    var attempts = 0;
    await tester.pumpWidget(
      PortaApp(
        takeExternalFile: () async {
          attempts++;
          return memorySelection(
            'external.txt',
            'External local content'.codeUnits,
          );
        },
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.byType(DocumentScreen), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(DocumentScreen), findsNothing);
    expect(find.text('PORTA'), findsOneWidget);
    expect(attempts, 1);
  });

  testWidgets(
    'multi-picker cancellation stays on Browse and duplicates are grouped',
    (tester) async {
      var requests = 0;
      final sample = file('Chosen.txt');
      await tester.pumpWidget(
        PortaApp(
          pickFiles: () async => ++requests == 1 ? [] : [sample, sample],
        ),
      );
      await tester.tap(find.text('Browse'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Select multiple files'));
      await tester.pumpAndSettle();
      expect(find.text('Select multiple files'), findsOneWidget);
      await tester.tap(find.text('Select multiple files'));
      await tester.pumpAndSettle();
      expect(find.text('1 chosen files'), findsOneWidget);
      expect(find.text('Chosen.txt'), findsOneWidget);
    },
  );

  testWidgets(
    'Recent offers row removal and confirmed clear without changing favorites',
    (tester) async {
      final library = LocalLibrary();
      addTearDown(library.dispose);
      final first = file('First.txt');
      await library.record(first);
      await library.record(file('Second.txt'));
      await library.setMembership([first], include: true);
      await tester.pumpWidget(PortaApp(library: library));
      await tester.tap(find.text('Recent'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('First.txt'));
      await tester.tap(find.byTooltip('File actions').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove from Recent'));
      await tester.pumpAndSettle();
      expect(library.recent.single.details.name, 'Second.txt');
      await tester.tap(find.text('Clear history'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(library.recent, hasLength(1));
      await tester.tap(find.text('Clear history'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Clear'));
      await tester.pumpAndSettle();
      expect(find.text('Nothing here yet.'), findsOneWidget);
      expect(library.favorites.single.reference, first.reference);
    },
  );
}
