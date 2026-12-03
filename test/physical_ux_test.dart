import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/app/porta_app.dart';
import 'package:porta/features/device_library/device_library.dart';
import 'package:porta/features/device_library/device_library_screen.dart';
import 'package:porta/features/documents/document_screen.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/library/folder_browser.dart';
import 'package:porta/features/library/local_library.dart';
import 'package:porta/features/library/library_view.dart';

import 'support/test_file_access.dart';

LibraryFile file(String name) =>
    LibraryFile(Uri.file('/fixtures/$name'), FileDetails(name: name));

void main() {
  testWidgets(
    'settings library hosts Manage storage access, Grant folder access, and direct volume open',
    (tester) async {
      const channel = MethodChannel('porta/file_picker');
      final messenger = tester.binding.defaultBinaryMessenger;
      var permission = 'limited';
      var settingsRequests = 0;
      var folderGrants = 0;
      var sharedRequests = 0;
      var downloadsRequests = 0;
      var pickFileDownloadsCalls = 0;
      final roots = <Map<String, Object?>>[
        {
          'uri': 'content://provider/tree/test',
          'name': 'Saved folder',
          'directory': true,
          'treeId': 'primary:Music',
        },
      ];
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'deviceIndexStatus':
            return {
              'access': permission,
              'mountedVolumes': [
                {
                  'id': '/storage/test',
                  'volumeId': 'primary',
                  'name': 'Internal storage',
                  'primary': true,
                  'removable': false,
                  'rootUri': 'file:///storage/test',
                },
              ],
            };
          case 'sharedStorageStatus':
            return permission;
          case 'sharedStorageSettings':
            settingsRequests++;
            return null;
          case 'listRoots':
            return roots;
          case 'pickFolder':
            folderGrants++;
            final added = {
              'uri': 'content://provider/tree/docs',
              'name': 'Granted docs',
              'directory': true,
              'treeId': 'primary:Documents',
            };
            roots.add(added);
            return added;
          case 'revokeTree':
            final target = (call.arguments as Map)['uri'];
            roots.removeWhere((r) => r['uri'] == target);
            return true;
          case 'sharedStorageRoots':
            sharedRequests++;
            return [
              {
                'id': 'primary',
                'uri': 'file:///storage/test',
                'name': 'Shared device',
                'directory': true,
                'primary': true,
              },
            ];
          case 'sharedStorageDownloads':
            downloadsRequests++;
            return {
              'uri': 'file:///storage/test/Download',
              'name': 'Downloads',
              'directory': true,
            };
          case 'pickFile':
            if (call.arguments is Map &&
                (call.arguments as Map)['downloads'] == true) {
              pickFileDownloadsCalls++;
            }
            return null;
        }
        throw StateError(call.method);
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      final library = DeviceLibrary(android: true, channel: channel);
      addTearDown(library.dispose);
      await library.sync();

      await tester.pumpWidget(
        MaterialApp(home: DeviceLibrarySettings(library: library)),
      );
      await tester.pumpAndSettle();
      expect(find.text('Manage storage access'), findsOneWidget);
      expect(find.text('Grant folder access'), findsOneWidget);
      expect(find.text('Saved folder'), findsOneWidget);
      expect(find.text('On this device'), findsNothing);
      expect(settingsRequests, 0);

      await tester.tap(find.text('Manage storage access'));
      await tester.pumpAndSettle();
      expect(find.text('Open Android settings'), findsOneWidget);
      await tester.tap(find.text('Open Android settings'));
      await tester.pumpAndSettle();
      expect(settingsRequests, 1);

      await tester.tap(find.text('Grant folder access'));
      await tester.pumpAndSettle();
      expect(folderGrants, 1);
      expect(find.text('Granted docs'), findsOneWidget);

      Future<void> resume() async {
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pumpAndSettle();
      }

      permission = 'granted';
      await resume();
      expect(find.text('Enabled'), findsOneWidget);

      final navigatedPaths = <List<BrowserEntry>>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Column(
                children: [
                  TextButton(
                    onPressed: () => openStorageVolume(
                      context,
                      volume: library.internalVolume,
                      device: library,
                      open: (_) async {},
                      onBatch: (_) async => false,
                      android: true,
                      channel: channel,
                      navigate: (path) async => navigatedPaths.add(path),
                    ),
                    child: const Text('Tap Internal'),
                  ),
                  TextButton(
                    onPressed: () => openDownloadsFolder(
                      context,
                      device: library,
                      open: (_) async {},
                      onBatch: (_) async => false,
                      android: true,
                      channel: channel,
                      navigate: (path) async => navigatedPaths.add(path),
                    ),
                    child: const Text('Tap Downloads'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Tap Internal'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Tap Downloads'));
      await tester.pumpAndSettle();

      expect(sharedRequests, 1);
      expect(downloadsRequests, 1);
      expect(pickFileDownloadsCalls, 0);
      expect(navigatedPaths.length, 2);
      expect(navigatedPaths[0].single.file.reference.path, '/storage/test');
      expect(navigatedPaths[1].single.file.reference.path, '/storage/test/Download');
      expect(navigatedPaths[1].single.file.details.name, 'Downloads');

      permission = 'limited';
      await library.sync();
      expect(library.access, DeviceAccess.limited);
    },
  );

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
      await tester.tap(find.byTooltip('Clear history'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(library.recent, hasLength(1));
      await tester.tap(find.byTooltip('Clear history'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Clear'));
      await tester.pumpAndSettle();
      expect(find.text('Nothing here yet.'), findsOneWidget);
      expect(library.favorites.single.reference, first.reference);
    },
  );

  testWidgets('Recent rows show their file type until selecting', (
    tester,
  ) async {
    final library = LocalLibrary();
    addTearDown(library.dispose);
    await library.record(file('First.txt'));
    await library.record(file('Second.txt'));
    await tester.pumpWidget(PortaApp(library: library));
    await tester.tap(find.text('Recent'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('First.txt'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.check_box_outline_blank), findsNothing);
    expect(find.byTooltip('Select file'), findsNWidgets(2));

    await tester.longPress(find.text('Second.txt'));
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsOneWidget);
    expect(find.byIcon(Icons.check_box), findsOneWidget);
    expect(find.byIcon(Icons.check_box_outline_blank), findsOneWidget);

    // Back ends the selection and the file types return.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.check_box), findsNothing);
    expect(find.byIcon(Icons.check_box_outline_blank), findsNothing);
  });
}
