import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/features/device_library/device_library.dart';
import 'package:porta/features/device_library/device_library_screen.dart';
import 'package:porta/features/library/browse_preferences.dart';
import 'package:porta/features/library/local_library.dart';
import 'package:porta/features/files/file_details.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('porta/test_device_index');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test(
    'forget sends the paths PORTA changed and nothing when there are none',
    () async {
      final sent = <List<Object?>>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'deviceIndexForget') {
          sent.add(
            (call.arguments as Map<Object?, Object?>)['paths']!
                as List<Object?>,
          );
          return null;
        }
        return {'access': 'granted', 'counts': <String, int>{}};
      });
      final library = DeviceLibrary(android: true, channel: channel);
      addTearDown(library.dispose);
      await library.forget(const []);
      expect(sent, isEmpty);
      await library.forget(['/storage/emulated/0/Music/a.mp3']);
      expect(sent.single, ['/storage/emulated/0/Music/a.mp3']);
    },
  );

  test(
    'limited access does not trigger a scan and returning with a grant does',
    () async {
      var access = 'limited';
      var incomplete = true;
      var starts = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'deviceIndexStart') {
          starts++;
          incomplete = false;
          return null;
        }
        expect(call.method, 'deviceIndexStatus');
        return {
          'access': access,
          'incomplete': incomplete,
          'last': incomplete ? null : 1700000000000,
          'volumes': [
            {'id': 'shared', 'name': 'Shared'},
            {'id': 'card', 'name': 'Test card'},
          ],
        };
      });
      final library = DeviceLibrary(android: true, channel: channel);
      addTearDown(library.dispose);
      await library.sync(autoStart: true);
      expect(library.access, DeviceAccess.limited);
      expect(starts, 0);

      access = 'granted';
      await library.sync(autoStart: true);
      expect(starts, 1);
      await library.sync(autoStart: true);
      expect(starts, 1);

      access = 'limited';
      await library.sync(autoStart: true);
      final page = await library.page(
        query: '',
        kind: null,
        volume: 'card',
        order: 'name',
        offset: 0,
      );
      expect(page.files, isEmpty);
      expect(starts, 1);
    },
  );

  test('pictures from other apps are off until asked for', () async {
    var on = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'deviceIndexAppMedia') {
        on = (call.arguments as Map)['include'] as bool;
        return null;
      }
      return {'access': 'granted', 'appMedia': on};
    });
    final library = DeviceLibrary(android: true, channel: channel);
    addTearDown(library.dispose);
    await library.sync();
    expect(library.appMedia, isFalse);
    await library.setAppMedia(true);
    expect(on, isTrue);
    expect(library.appMedia, isTrue);
  });

  testWidgets('search results can be selected, and Back ends it', (
    tester,
  ) async {
    await BrowsePreferences.shared.reset();
    addTearDown(BrowsePreferences.shared.reset);
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'deviceIndexStatus') {
        return {
          'access': 'granted',
          'last': 1700000000000,
          'volumes': <Object>[],
        };
      }
      if (call.method != 'deviceIndexPage') return null;
      return {
        'hasMore': false,
        'pageSize': 2,
        'items': [
          for (final name in ['a.txt', 'b.txt'])
            {
              'name': name,
              'uri': 'file:///storage/shared/$name',
              'parent': '/storage/shared',
              'volume': 'Shared',
            },
        ],
      };
    });
    final library = DeviceLibrary(android: true, channel: channel);
    addTearDown(library.dispose);
    await library.sync();
    final opened = <LibraryFile>[];
    final acted = <LibraryFile>[];
    await tester.pumpWidget(
      MaterialApp(
        home: DeviceLibraryScreen(
          title: 'Search',
          library: library,
          onOpen: opened.add,
          onMenu: (_) {},
          onSaved: () {},
          onBatch: (files) async {
            acted.addAll(files);
            return true;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    final boxes = find.byIcon(Icons.check_box_outline_blank);
    expect(boxes, findsNothing);
    await tester.tap(find.byTooltip('Select files'));
    await tester.pumpAndSettle();
    expect(boxes, findsNWidgets(2));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(boxes, findsNothing);

    await tester.tap(find.byTooltip('Select files'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('a.txt'));
    await tester.pumpAndSettle();
    expect(opened, isEmpty);
    expect(find.text('1 selected'), findsOneWidget);
    await tester.tap(find.text('Actions'));
    await tester.pumpAndSettle();
    expect([for (final file in acted) file.details.name], ['a.txt']);
    expect(find.text('1 selected'), findsNothing);
  });

  testWidgets('the order and grid of a search are kept for the next one', (
    tester,
  ) async {
    await BrowsePreferences.shared.reset();
    addTearDown(BrowsePreferences.shared.reset);
    final orders = <Object?>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'deviceIndexStatus') {
        return {
          'access': 'granted',
          'last': 1700000000000,
          'volumes': <Object>[],
        };
      }
      if (call.method != 'deviceIndexPage') return null;
      orders.add((call.arguments as Map)['order']);
      return {'hasMore': false, 'pageSize': 0, 'items': <Object>[]};
    });
    final library = DeviceLibrary(android: true, channel: channel);
    addTearDown(library.dispose);
    await library.sync();
    Widget screen() => MaterialApp(
      home: DeviceLibraryScreen(
        key: UniqueKey(),
        title: 'Search',
        library: library,
        onOpen: (_) {},
        onMenu: (_) {},
        onSaved: () {},
      ),
    );
    await tester.pumpWidget(screen());
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Show as grid'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Name'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Date modified').last);
    await tester.pumpAndSettle();

    await tester.pumpWidget(screen());
    await tester.pumpAndSettle();
    expect(find.byTooltip('Show as list'), findsOneWidget);
    expect(find.text('Date modified'), findsOneWidget);
    expect(orders.last, 'date');
  });

  testWidgets(
    'global search pages nested results and drops them after revocation',
    (tester) async {
      var access = 'granted';
      var cardMounted = true;
      final requests = <Map<Object?, Object?>>[];
      var scans = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'deviceIndexStart') {
          scans++;
          return null;
        }
        if (call.method == 'deviceIndexStatus') {
          return {
            'access': access,
            'last': 1700000000000,
            'volumes': access == 'granted'
                ? [
                    {'id': 'shared', 'name': 'Shared'},
                    if (cardMounted) {'id': 'card', 'name': 'Test card'},
                  ]
                : [],
          };
        }
        expect(call.method, 'deviceIndexPage');
        final args = (call.arguments as Map).cast<Object?, Object?>();
        requests.add(args);
        final page = (args['offset'] as int) == 0 ? 1 : 2;
        return {
          'hasMore': page == 1,
          'pageSize': 1,
          'items': [
            {
              'name': 'Assignment-$page.pdf',
              'uri':
                  'file:///storage/shared/Documents/University/Assignment-$page.pdf',
              'parent': '/storage/shared/Documents/University',
              'volume': 'Shared',
            },
          ],
        };
      });

      final library = DeviceLibrary(android: true, channel: channel);
      addTearDown(library.dispose);
      final opened = <LibraryFile>[];
      await library.sync();
      await tester.pumpWidget(
        MaterialApp(
          home: DeviceLibraryScreen(
            title: 'Search',
            library: library,
            onOpen: opened.add,
            onMenu: (_) {},
            onSaved: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      // The last look was long ago, so opening the search looks again.
      expect(scans, 1);
      await tester.enterText(find.byType(TextField).first, 'aSSignment');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(requests.last['query'], 'aSSignment');
      expect(requests.last['extension'], isNull);
      expect(requests.last['folder'], '');

      await tester.enterText(find.byType(TextField).last, 'university');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(requests.last['folder'], 'university');
      expect(requests.last['query'], 'aSSignment');
      await tester.enterText(find.byType(TextField).last, '');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(find.text('Assignment-1.pdf'), findsOneWidget);
      await tester.tap(find.text('Load more results'));
      await tester.pumpAndSettle();
      expect(requests.last['offset'], 1);
      expect(find.text('Assignment-2.pdf'), findsOneWidget);
      await tester.tap(find.text('Assignment-2.pdf'));
      expect(
        opened.single.reference.path,
        endsWith('/University/Assignment-2.pdf'),
      );

      await tester.tap(find.text('All volumes'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Test card').last);
      await tester.pumpAndSettle();
      expect(requests.last['volume'], 'card');
      cardMounted = false;
      await library.sync();
      await tester.pumpAndSettle();
      expect(requests.last['volume'], isNull);
      expect(
        find.textContaining('selected storage volume is unavailable'),
        findsOneWidget,
      );

      access = 'limited';
      await library.sync();
      await tester.pumpAndSettle();
      expect(find.text('Assignment-2.pdf'), findsNothing);
      expect(find.text('Browse saved files'), findsOneWidget);
    },
  );

  testWidgets(
    'clear index leaves saved Favorites, Recent and collections intact',
    (tester) async {
      final saved = LocalLibrary();
      addTearDown(saved.dispose);
      final file = LibraryFile(
        Uri.file('/fixture/saved.txt'),
        const FileDetails(name: 'saved.txt'),
      );
      await saved.record(file);
      await saved.toggleFavorite(file);
      await saved.createCollection('Study');
      await saved.toggleMember('Study', file);
      var cleared = false;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'deviceIndexClear') {
          cleared = true;
          return null;
        }
        expect(call.method, 'deviceIndexStatus');
        return {
          'access': 'granted',
          'counts': cleared ? <String, int>{} : {'documents': 12},
          'paused': cleared,
        };
      });
      final library = DeviceLibrary(android: true, channel: channel);
      addTearDown(library.dispose);
      await library.sync();
      await tester.pumpWidget(
        MaterialApp(home: DeviceLibrarySettings(library: library)),
      );
      await tester.scrollUntilVisible(find.text('Clear library index'), 300);
      await tester.tap(find.text('Clear library index'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Clear index'));
      await tester.pumpAndSettle();
      expect(cleared, isTrue);
      expect(library.count, 0);
      expect(saved.recent.single.reference, file.reference);
      expect(saved.favorites.single.reference, file.reference);
      expect(saved.members('Study').single.reference, file.reference);
    },
  );

  testWidgets('permission explanation lets the user keep limited access', (
    tester,
  ) async {
    var settings = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'deviceIndexStatus') return {'access': 'limited'};
      if (call.method == 'sharedStorageSettings') settings++;
      return null;
    });
    final library = DeviceLibrary(android: true, channel: channel);
    addTearDown(library.dispose);
    await library.sync();
    await tester.pumpWidget(
      MaterialApp(
        home: DeviceLibraryScreen(
          title: 'Search',
          library: library,
          onOpen: (_) {},
          onMenu: (_) {},
          onSaved: () {},
        ),
      ),
    );
    await tester.tap(find.text('Enable device library'));
    await tester.pumpAndSettle();
    expect(find.text('Search shared storage'), findsOneWidget);
    await tester.tap(find.text('Keep limited access'));
    await tester.pumpAndSettle();
    expect(settings, 0);
    await tester.tap(find.text('Enable device library'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open Android settings'));
    await tester.pumpAndSettle();
    expect(settings, 1);
  });
}
