import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/app/porta_app.dart';
import 'package:porta/features/bin/bin.dart';
import 'package:porta/features/audio/domain/audio_track.dart';
import 'package:porta/features/audio/domain/duplicates.dart';
import 'package:porta/features/bin/delete_files.dart';
import 'package:porta/features/cleanup/clean_up_data.dart';
import 'package:porta/features/cleanup/clean_up_home.dart';
import 'package:porta/features/cleanup/file_list_screen.dart';
import 'package:porta/features/cleanup/same_files.dart';
import 'package:porta/features/cleanup/smaller_copy.dart';
import 'package:porta/features/images/data/image_platform.dart';
import 'package:porta/features/device_library/device_library.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/library/local_library.dart';
import 'package:porta/features/video/domain/cleanup.dart';
import 'package:porta/features/video/domain/video_item.dart';

void main() {
  late Directory root;
  setUp(() => root = Directory.systemTemp.createTempSync('porta-cleanup'));
  tearDown(() => root.deleteSync(recursive: true));

  LibraryFile file(String name, int bytes) {
    final file = File('${root.path}/$name')
      ..createSync(recursive: true)
      ..writeAsBytesSync(Uint8List(bytes));
    return LibraryFile(file.uri, FileDetails(name: name, byteLength: bytes));
  }

  CleanUpData libraries(List<LibraryFile> files) =>
      CleanUpData(libraryFiles: () async => files);

  List<String> names(List<LibraryFile> files) => [
    for (final file in files) file.details.name,
  ];

  test('largest lists the biggest deletable files, by kind', () async {
    final song = file('song.mp3', 30);
    final data = libraries([
      file('small.jpg', 10),
      file('film.mp4', 50),
      song,
      song,
      file('empty.txt', 0),
      LibraryFile(
        Uri.parse('content://picked/1'),
        const FileDetails(name: 'picked.pdf', byteLength: 999),
      ),
      LibraryFile(
        File('${root.path}/gone.pdf').uri,
        const FileDetails(name: 'gone.pdf', byteLength: 999),
      ),
    ]);
    expect(names(await data.largest(null)), [
      'film.mp4',
      'song.mp3',
      'small.jpg',
    ]);
    expect(names(await data.largest(FileKind.audio)), ['song.mp3']);
  });

  testWidgets('with all files access it asks the index and shows space', (
    tester,
  ) async {
    const channel = MethodChannel('cleanup-test');
    final asked = <Object?>[];
    final found = file('huge.iso', 40);
    var scans = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      switch (call.method) {
        case 'deviceIndexStatus':
          return {'access': 'granted', 'last': 1000};
        case 'deviceIndexStart':
          scans++;
          return null;
        case 'deviceIndexSummary':
          return {
            'volumes': [
              {'name': 'Phone', 'total': 4 << 30, 'free': 1 << 30},
            ],
            'bytes': {'images': 2 << 20, 'other': 3 << 20},
          };
        case 'deviceIndexPage':
          asked.add(call.arguments);
          return {
            'items': [
              {
                'uri': '${found.reference}',
                'name': 'huge.iso',
                'bytes': 40,
                'parent': root.path,
              },
            ],
          };
      }
      return null;
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    final device = DeviceLibrary(android: true, channel: channel);
    addTearDown(device.dispose);
    await device.sync();
    final data = CleanUpData(device: device, libraryFiles: () async => []);
    expect(names(await data.largest(FileKind.other)), ['huge.iso']);
    expect(
      asked.single,
      allOf(
        containsPair('order', 'size'),
        containsPair('kind', 'other'),
        containsPair('limit', 100),
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: CleanUpHome(
          data: data,
          bin: Bin(),
          library: LocalLibrary(),
          onOpen: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(scans, 1);
    expect(find.text('1.0 GB free of 4.0 GB'), findsOneWidget);
    expect(find.text('2.0 MB'), findsOneWidget);
    expect(find.text('3.0 MB'), findsOneWidget);
    expect(find.textContaining('libraries are counted'), findsNothing);
  });

  testWidgets('nothing is chosen for the person, and delete goes to the bin', (
    tester,
  ) async {
    final files = [file('keep.mp4', 50), file('drop.jpg', 20)];
    final bin = Bin();
    var changed = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: CleanUpHome(
          data: libraries(files),
          bin: bin,
          library: LocalLibrary(),
          onOpen: (_) {},
          onChanged: () => changed++,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('libraries are counted'), findsOneWidget);
    expect(find.text('Empty'), findsOneWidget);

    await tester.tap(find.text('Large files'));
    await tester.pumpAndSettle();
    expect(find.byType(FileListScreen), findsOneWidget);
    expect(find.text('Other files'), findsNothing);
    expect(
      tester.widgetList<Checkbox>(find.byType(Checkbox)).map((b) => b.value),
      [false, false],
    );
    expect(
      tester.widget<TextButton>(find.widgetWithText(TextButton, 'Delete')),
      isA<TextButton>().having((b) => b.onPressed, 'onPressed', isNull),
    );
    expect(find.textContaining('still take space'), findsNothing);

    await tester.tap(find.byType(Checkbox).last);
    await tester.pump();
    await tester.tap(find.text('Delete (1)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Move to bin'));
    // Moving the file is real disk work, which pumps alone never finish.
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump(const Duration(milliseconds: 300));
    }

    expect(File('${root.path}/drop.jpg').existsSync(), isFalse);
    expect(File('${root.path}/keep.mp4').existsSync(), isTrue);
    expect(bin.items.single.bytes, 20);
    expect(changed, 1);
    expect(find.text('drop.jpg'), findsNothing);
    expect(find.text('keep.mp4'), findsOneWidget);
    expect(find.textContaining('still take space'), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('1 file · 20 bytes, still taking space'), findsOneWidget);
  });

  Future<void> disk(WidgetTester tester) async {
    // Comparing and moving files is real disk work.
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump(const Duration(milliseconds: 300));
    }
  }

  LibraryFile copy(String name, List<int> bytes, {int age = 0}) {
    final file = File('${root.path}/$name')
      ..createSync(recursive: true)
      ..writeAsBytesSync(bytes)
      ..setLastModifiedSync(DateTime(2020).add(Duration(days: 100 - age)));
    return LibraryFile(
      file.uri,
      FileDetails(name: name.split('/').last, byteLength: bytes.length),
    );
  }

  test('identical copies keep a favorite, then the camera, then age', () async {
    final old = copy('old.jpg', [1, 2, 3], age: 50);
    final camera = copy('DCIM/camera.jpg', [1, 2, 3]);
    final fresh = copy('fresh.jpg', [1, 2, 3], age: 1);
    final other = copy('same-size.jpg', [9, 9, 9]);
    final library = LocalLibrary();
    final data = libraries([fresh, other, camera, old, old]);

    final found = await data.identical(library);
    expect(found.truncated, isFalse);
    expect(names(found.sets.single), ['camera.jpg', 'old.jpg', 'fresh.jpg']);

    await library.toggleFavorite(fresh);
    expect(names((await data.identical(library)).sets.single), [
      'fresh.jpg',
      'camera.jpg',
      'old.jpg',
    ]);
  });

  test('with all files access copies come from the index', () async {
    const channel = MethodChannel('cleanup-same');
    final a = copy('a.bin', [4, 4]);
    final b = copy('b.bin', [4, 4]);
    final messenger =
        TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'deviceIndexStatus') return {'access': 'granted'};
      if (call.method != 'deviceIndexSameSize') return null;
      return {
        'hasMore': true,
        'items': [
          for (final file in [a, b])
            {
              'uri': '${file.reference}',
              'name': file.details.name,
              'bytes': 2,
              'parent': root.path,
            },
        ],
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final device = DeviceLibrary(android: true, channel: channel);
    addTearDown(device.dispose);
    await device.sync();
    final data = CleanUpData(device: device, libraryFiles: () async => []);
    final found = await data.identical(LocalLibrary());
    expect(found.truncated, isTrue);
    expect(found.sets.single, hasLength(2));
  });

  testWidgets('extra copies are chosen only on request, and one stays', (
    tester,
  ) async {
    final files = [
      copy('one.txt', [7, 7, 7], age: 9),
      copy('two.txt', [7, 7, 7]),
    ];
    final bin = Bin();
    await tester.pumpWidget(
      MaterialApp(
        home: CleanUpHome(
          data: libraries(files),
          bin: bin,
          library: LocalLibrary(),
          onOpen: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Identical copies'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await disk(tester);

    Iterable<bool?> ticks() =>
        tester.widgetList<Checkbox>(find.byType(Checkbox)).map((b) => b.value);
    expect(ticks(), [false, false]);
    expect(find.textContaining('Suggested to keep'), findsOneWidget);

    // Choosing every copy is refused.
    await tester.tap(find.byType(Checkbox).first);
    await tester.tap(find.byType(Checkbox).last);
    await tester.pump();
    await tester.tap(find.text('Delete (2)'));
    await disk(tester);
    expect(find.text('Keep at least one copy of each file.'), findsOneWidget);
    expect(find.text('Move to bin'), findsNothing);

    // A copy that changed since it was compared is not deleted.
    await tester.tap(find.text('Select extra copies'));
    await tester.pump();
    expect(ticks(), [false, true]);
    File('${root.path}/two.txt').writeAsBytesSync([7, 7, 8]);
    await tester.tap(find.text('Delete (1)'));
    await disk(tester);
    expect(find.text('Move to bin'), findsNothing);
    expect(bin.items, isEmpty);

    File('${root.path}/two.txt').writeAsBytesSync([7, 7, 7]);
    await tester.tap(find.text('Delete (1)'));
    await disk(tester);
    await tester.tap(find.text('Move to bin'));
    await disk(tester);
    expect(File('${root.path}/one.txt').existsSync(), isTrue);
    expect(File('${root.path}/two.txt').existsSync(), isFalse);
    expect(find.text('No identical copies found.'), findsOneWidget);
    expect(find.textContaining('still take space'), findsOneWidget);
  });

  test('downloads, screen captures and empty files are told apart', () async {
    final data = libraries([
      copy('Download/new.zip', [1, 2, 3, 4], age: 1),
      copy('Download/old.apk', [1], age: 30),
      copy('Downloadish/no.zip', [1, 2]),
      copy('Screenshots/shot.png', [1, 2, 3], age: 2),
      copy('Movies/Screenrecorder-1.mp4', [1, 2, 3, 4, 5], age: 20),
      copy('Screenshots/notes.txt', [1]),
      copy('nothing.txt', []),
      copy('.nomedia', []),
    ]);
    expect(names(await data.downloads()), ['new.zip', 'old.apk']);
    expect(names(await data.downloads(oldest: true)), ['old.apk', 'new.zip']);
    expect(names(await data.downloads(installers: true)), ['old.apk']);
    expect(names(await data.screenshots()), [
      'Screenrecorder-1.mp4',
      'shot.png',
    ]);
    expect(names(await data.screenshots(oldest: true)), [
      'Screenrecorder-1.mp4',
      'shot.png',
    ]);
    expect(names(await data.empty()), ['nothing.txt']);
  });

  test('with all files access the lists ask the index for them', () async {
    const channel = MethodChannel('cleanup-lists');
    final asked = <Map<Object?, Object?>>[];
    final inside = copy('Download/in.bin', [1]);
    final beside = copy('Download-old/out.bin', [1]);
    final messenger =
        TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'deviceIndexStatus') {
        return {
          'access': 'granted',
          'volumes': [
            {
              'id': root.path,
              'name': 'Phone',
              'primary': true,
              'downloadsUri': '${Uri.directory('${root.path}/Download')}',
            },
          ],
        };
      }
      if (call.method != 'deviceIndexPage') return null;
      asked.add(call.arguments as Map<Object?, Object?>);
      return {
        'items': [
          for (final file in [inside, beside])
            {
              'uri': '${file.reference}',
              'name': file.details.name,
              'bytes': 1,
              'parent': root.path,
            },
        ],
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final device = DeviceLibrary(android: true, channel: channel);
    addTearDown(device.dispose);
    await device.sync();
    final data = CleanUpData(device: device, libraryFiles: () async => []);

    expect(names(await data.downloads(oldest: true)), ['in.bin']);
    expect(asked.last, containsPair('order', 'oldest'));
    expect(asked.last, containsPair('folder', '${root.path}/Download'));
    await data.downloads(installers: true);
    expect(asked.last, containsPair('extension', 'apk'));
    await data.empty();
    expect(asked.last, containsPair('order', 'smallest'));
    asked.clear();
    await data.screenshots();
    expect(asked.map((call) => (call['folder'], call['query'])), [
      ('screen', ''),
      (null, 'screen'),
    ]);
  });

  testWidgets('every card opens its screen', (tester) async {
    var opened = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: CleanUpHome(
          data: libraries([]),
          bin: Bin(),
          library: LocalLibrary(),
          onOpen: (_) {},
          tools: [
            CleanUpTool(
              title: 'Elsewhere',
              subtitle: '',
              icon: Icons.star,
              open: () async {
                opened++;
                return const Scaffold(body: Text('their screen'));
              },
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    // A card with nothing in it waits under one line.
    expect(find.text('Downloads'), findsNothing);
    await tester.tap(find.text('Nothing to clear (4)'));
    await tester.pumpAndSettle();
    for (final (card, chips) in const [
      ('Downloads', ['Biggest', 'Oldest', 'App installers']),
      ('Screenshots and recordings', ['Oldest', 'Biggest']),
      ('Empty files', <String>[]),
    ]) {
      await tester.scrollUntilVisible(find.text(card), 100);
      await tester.tap(find.text(card));
      await tester.pumpAndSettle();
      expect(find.byType(FileListScreen), findsOneWidget, reason: card);
      expect(find.byType(ChoiceChip), findsNWidgets(chips.length));
      for (final chip in chips) {
        await tester.tap(find.widgetWithText(ChoiceChip, chip));
        await tester.pumpAndSettle();
      }
      expect(find.text('Nothing to clear here.'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
    }
    await tester.scrollUntilVisible(find.text('Elsewhere'), 100);
    await tester.tap(find.text('Elsewhere'));
    await tester.pumpAndSettle();
    expect(find.text('their screen'), findsOneWidget);
    expect(opened, 1);
  });

  testWidgets('the installers chip lists only app packages', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: CleanUpHome(
          data: libraries([
            copy('Download/app.apk', [1]),
            copy('Download/photos.zip', [1, 2]),
          ]),
          bin: Bin(),
          library: LocalLibrary(),
          onOpen: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Downloads'));
    await tester.pumpAndSettle();
    expect(find.text('photos.zip'), findsOneWidget);
    await tester.tap(find.widgetWithText(ChoiceChip, 'App installers'));
    await tester.pumpAndSettle();
    expect(find.text('app.apk'), findsOneWidget);
    expect(find.text('photos.zip'), findsNothing);
  });

  testWidgets('a smaller copy offers to delete the original, and asks', (
    tester,
  ) async {
    final bin = Bin();
    final files = [
      copy('Download/scan.pdf', List.filled(100, 1)),
      copy('Download/song.mp3', [1, 2]),
    ];
    var size = 200;
    await tester.pumpWidget(
      MaterialApp(
        home: CleanUpHome(
          data: libraries(files),
          bin: bin,
          library: LocalLibrary(),
          onOpen: (_) {},
          shrink: (context, file) async {
            final made = File('${root.path}/Download/made-$size.pdf')
              ..writeAsBytesSync(List.filled(size, 1));
            return made.uri;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Downloads'));
    await tester.pumpAndSettle();
    final button = find.byTooltip('Make a smaller copy');
    expect(button, findsOneWidget);

    // A copy that is not smaller never leads to deleting.
    await tester.tap(button);
    await disk(tester);
    expect(find.textContaining('not smaller'), findsOneWidget);
    expect(find.text('Smaller copy saved'), findsNothing);

    size = 10;
    await tester.tap(button.first);
    await disk(tester);
    // Before anything goes, what the copy does not have is said.
    expect(find.textContaining('pictures of the pages'), findsOneWidget);
    await tester.tap(find.text('Keep both'));
    await disk(tester);
    expect(bin.items, isEmpty);

    size = 9;
    await tester.tap(
      find.descendant(
        of: find.widgetWithText(ListTile, 'scan.pdf'),
        matching: button,
      ),
    );
    await disk(tester);
    await tester.tap(find.text('Delete original…'));
    await disk(tester);
    expect(bin.items, isEmpty, reason: 'the usual question comes first');
    await tester.tap(find.text('Move to bin'));
    await disk(tester);
    expect(bin.items.single.name, 'scan.pdf');
    expect(find.text('scan.pdf'), findsNothing);
    expect(find.textContaining('still take space'), findsOneWidget);
  });

  testWidgets('a photo is copied through Save a copy', (tester) async {
    late LibraryFile photo;
    await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawColor(Colors.red, BlendMode.src);
      final image = await recorder.endRecording().toImage(40, 30);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      photo = copy('photo.png', png!.buffer.asUint8List());
    });
    Uri? saved;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async => saved = await saveSmallerCopy(
                context,
                photo,
                platform: ImagePlatform(android: false),
              ),
              child: const Text('go'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await disk(tester);
    await disk(tester);
    await disk(tester);
    await tester.tap(find.text('Save copy'));
    await disk(tester);
    expect(saved, isNotNull);
    expect(File.fromUri(saved!).existsSync(), isTrue);
    expect(saved, isNot(photo.reference));
  });

  testWidgets('the bin note stays in sight, and chips start on the left', (
    tester,
  ) async {
    final files = [
      for (var i = 0; i < 12; i++) ...[
        copy('Download/a$i.txt', List.filled(i + 1, 1), age: 9),
        copy('Download/b$i.txt', List.filled(i + 1, 1)),
      ],
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: CleanUpHome(
          data: libraries(files),
          bin: Bin(),
          library: LocalLibrary(),
          onOpen: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Downloads'));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.byType(ChoiceChip).first).dx, 16);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.tap(find.text('Identical copies'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    for (var i = 0; i < 20 && find.byType(Checkbox).evaluate().isEmpty; i++) {
      await disk(tester);
    }
    await tester.drag(find.byType(ListView).last, const Offset(0, -900));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Checkbox).last);
    await tester.pump();
    await tester.tap(find.text('Delete (1)'));
    await disk(tester);
    await tester.tap(find.text('Move to bin'));
    await disk(tester);
    expect(
      find.textContaining('still take space').hitTestable(),
      findsOneWidget,
    );
  });

  testWidgets('each card says what it holds, the biggest first', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 1600);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: CleanUpHome(
          data: libraries([
            file('film.mp4', 3000),
            copy('Download/app.apk', List.filled(40, 1)),
          ]),
          bin: Bin(),
          library: LocalLibrary(),
          onOpen: (_) {},
          tools: [
            CleanUpTool(
              title: 'Between',
              subtitle: 'Elsewhere',
              icon: Icons.star,
              open: () async => const Scaffold(),
              measure: () async => (files: 1, bytes: 500),
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    double top(String text) => tester.getTopLeft(find.text(text)).dy;
    expect(top('Large files'), lessThan(top('Between')));
    expect(top('Between'), lessThan(top('Downloads')));
    // What has to be compared first claims no size, and comes after.
    expect(top('Downloads'), lessThan(top('Identical copies')));
    expect(
      tester
          .widget<ListTile>(find.widgetWithText(ListTile, 'Identical copies'))
          .trailing,
      isA<Row>().having((row) => row.children.length, 'no size', 1),
    );
    expect(find.text('2 files'), findsOneWidget);
    for (final (card, size) in const [
      ('Large files', '3.0 KB'),
      ('Downloads', '40 bytes'),
    ]) {
      expect(
        find.descendant(
          of: find.widgetWithText(ListTile, card),
          matching: find.text(size),
        ),
        findsOneWidget,
        reason: card,
      );
    }
    expect(find.text('Nothing to clear (2)'), findsOneWidget);
  });

  testWidgets('one look at a time, and a change meanwhile is looked at', (
    tester,
  ) async {
    final asked = <Completer<Gain>>[];
    final bin = Bin();
    await tester.pumpWidget(
      MaterialApp(
        home: CleanUpHome(
          data: libraries([]),
          bin: bin,
          library: LocalLibrary(),
          onOpen: (_) {},
          tools: [
            CleanUpTool(
              title: 'Slow',
              subtitle: '',
              icon: Icons.star,
              open: () async => const Scaffold(),
              measure: () {
                asked.add(Completer<Gain>());
                return asked.last.future;
              },
            ),
          ],
        ),
      ),
    );
    await tester.pump();
    expect(asked, hasLength(1));

    final binned = file('later.bin', 5);
    await tester.runAsync(() => bin.moveIn(binned.reference));
    await tester.pump();
    expect(asked, hasLength(1));

    asked.first.complete((files: 1, bytes: 10));
    await tester.pump();
    await tester.pump();
    expect(asked, hasLength(2));
    asked.last.complete((files: 2, bytes: 20));
    await tester.pumpAndSettle();
    expect(find.text('2 files'), findsOneWidget);
    expect(find.text('20 bytes'), findsOneWidget);
  });

  testWidgets('a kind in the storage bar opens its files', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: CleanUpHome(
          data: libraries([file('film.mp4', 300), file('face.jpg', 20)]),
          bin: Bin(),
          library: LocalLibrary(),
          onOpen: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    // A kind with nothing is not listed.
    expect(find.text('Documents'), findsNothing);
    await tester.tap(find.widgetWithText(ListTile, 'Images'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Images')),
      isA<ChoiceChip>().having((chip) => chip.selected, 'selected', isTrue),
    );
    expect(find.text('face.jpg'), findsOneWidget);
    expect(find.text('film.mp4'), findsNothing);
  });

  testWidgets('after deleting, the bin can be emptied, and it asks', (
    tester,
  ) async {
    final files = [file('drop.jpg', 20)];
    final bin = Bin();
    await tester.pumpWidget(
      MaterialApp(
        home: CleanUpHome(
          data: libraries(files),
          bin: bin,
          library: LocalLibrary(),
          onOpen: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Large files'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Checkbox));
    await tester.pump();
    await tester.tap(find.text('Delete (1)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Move to bin'));
    await disk(tester);

    await tester.tap(find.text('Empty bin to free 20 bytes'));
    await tester.pumpAndSettle();
    expect(find.text('Empty the bin?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await disk(tester);
    expect(bin.items, hasLength(1));

    await tester.tap(find.text('Empty bin to free 20 bytes'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Empty bin'));
    await disk(tester);
    expect(bin.items, isEmpty);
    expect(find.textContaining('still take space'), findsNothing);
  });

  testWidgets('what nothing here counts is shown as apps and system', (
    tester,
  ) async {
    const channel = MethodChannel('cleanup-pages');
    final asked = <int>[];
    final one = copy('Download/one.bin', List.filled(10, 1));
    final two = copy('Download/two.bin', List.filled(20, 1));
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      Map<String, Object?> row(LibraryFile found) => {
        'uri': '${found.reference}',
        'name': found.details.name,
        'bytes': found.details.byteLength,
        'parent': root.path,
      };
      switch (call.method) {
        case 'deviceIndexStatus':
          return {
            'access': 'granted',
            'last': 1000,
            'mountedVolumes': [
              {
                'id': 'main',
                'name': 'Phone',
                'primary': true,
                'downloadsUri': '${Uri.directory('${root.path}/Download')}',
              },
            ],
          };
        case 'deviceIndexSummary':
          return {
            'volumes': [
              {'name': 'Phone', 'total': 4 << 30, 'free': 1 << 30},
            ],
            'bytes': {'other': 1 << 30},
          };
        case 'deviceIndexPage':
          final arguments = call.arguments as Map;
          // Download is the only list asked for by folder here.
          if (arguments['folder'] == null || arguments['folder'] == 'screen') {
            return {'items': <Object?>[]};
          }
          final offset = arguments['offset'] as int;
          asked.add(offset);
          return {
            'items': [row(offset == 0 ? two : one)],
            'hasMore': offset == 0,
          };
      }
      return null;
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    final device = DeviceLibrary(android: true, channel: channel);
    addTearDown(device.dispose);
    await device.sync();
    final data = CleanUpData(device: device, libraryFiles: () async => []);

    // The index hands a long folder over page by page.
    expect(names(await data.downloads()), ['two.bin', 'one.bin']);
    expect(asked, [0, 1]);

    await tester.pumpWidget(
      MaterialApp(
        home: CleanUpHome(
          data: data,
          bin: Bin(),
          library: LocalLibrary(),
          onOpen: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Apps and system'), findsOneWidget);
    expect(find.text('2.0 GB'), findsOneWidget);
    expect(find.text('Other files'), findsOneWidget);
  });

  test('the other clean-ups say what they would offer', () {
    VideoItem video(
      String name,
      int bytes, {
      Duration length = const Duration(seconds: 9),
    }) => VideoItem(
      reference: Uri.file('/v/$name'),
      details: FileDetails(name: name, byteLength: bytes),
      info: VideoInfo(duration: length),
    );
    final items = [
      video('a.mp4', 100),
      video('a copy.mp4', 100),
      video('old.mp4', 30),
      video('empty.mp4', 0),
      video('fine.mp4', 70),
    ];
    // One of each set of copies stays, and nothing is counted twice.
    expect(
      cleanupGain(
        items,
        watched: (item) => item.details.name != 'fine.mp4',
        lastWatched: (item) =>
            item.details.name == 'old.mp4' ? DateTime(2026) : null,
        now: DateTime(2027),
      ),
      (files: 3, bytes: 130),
    );

    AudioTrack song(String path, int bytes, String title) => AudioTrack(
      reference: Uri.file(path),
      details: FileDetails(name: '$title.mp3', byteLength: bytes),
      tags: AudioTags(title: title, artist: 'Someone'),
      duration: const Duration(minutes: 3),
    );
    expect(
      duplicateGain([
        song('/a/same.mp3', 40, 'Same'),
        song('/b/same.mp3', 40, 'Same'),
        song('/c/other.mp3', 90, 'Other'),
      ]),
      (files: 1, bytes: 40),
    );
  });

  test('a stale row for a binned file keeps what PORTA knows', () async {
    final forgotten = <Uri>[];
    final bin = Bin()
      ..follow(BinFollower(onForgotten: (uri) async => forgotten.add(uri)));
    final song = copy('song.mp3', [1, 2, 3]);
    final gone = copy('gone.mp3', [1]);
    File.fromUri(gone.reference).deleteSync();
    await bin.moveIn(song.reference);

    for (final forGood in [false, true]) {
      await removeFiles(bin, null, [FileToDelete.of(song)], forGood: forGood);
    }
    expect(forgotten, isEmpty);
    expect(bin.items, hasLength(1));

    // A leftover entry for a file that is simply gone is still tidied away.
    await removeFiles(bin, null, [FileToDelete.of(gone)]);
    expect(forgotten, [gone.reference]);
  });

  test('a file listed as empty that has content is not offered', () async {
    final full = copy('download.part', [1, 2, 3]);
    final data = libraries([
      LibraryFile(
        full.reference,
        const FileDetails(name: 'download.part', byteLength: 0),
      ),
      copy('nothing.txt', []),
    ]);
    expect(names(await data.empty()), ['nothing.txt']);
  });

  testWidgets('an empty file that filled up meanwhile is kept', (tester) async {
    final bin = Bin();
    await tester.pumpWidget(
      MaterialApp(
        home: CleanUpHome(
          data: libraries([copy('nothing.txt', [])]),
          bin: bin,
          library: LocalLibrary(),
          onOpen: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Empty files'), 100);
    await tester.tap(find.text('Empty files'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Checkbox));
    await tester.pump();
    File('${root.path}/nothing.txt').writeAsStringSync('now it has words');
    await tester.tap(find.text('Delete (1)'));
    await disk(tester);
    await tester.tap(find.text('Move to bin'));
    await disk(tester);
    expect(File('${root.path}/nothing.txt').existsSync(), isTrue);
    expect(bin.items, isEmpty);
    expect(find.textContaining('not empty any more'), findsOneWidget);
  });

  test('a photo copy says it loses the place and the detail', () {
    final words = copyLoses(
      LibraryFile(Uri.file('/x/a.jpg'), const FileDetails(name: 'a.jpg')),
    );
    expect(words, contains('fewer pixels'));
    expect(words, contains('where it was taken'));
  });

  test('the copy to keep is the original, and a ringtone where it rings', () {
    Uri best(List<String> paths) {
      final files = [for (final path in paths) Uri.file('/s/$path')];
      // The copy is the older of the two, as a copy that keeps dates can be.
      DateTime age(Uri uri) => DateTime(2020 + files.indexOf(uri));
      files.sort((a, b) => compareWorthKeeping(a, b, age(a), age(b)));
      return files.first;
    }

    for (final (copy, original) in [
      ('DCIM/name (1).JPG', 'DCIM/name.JPG'),
      ('a/report - Copy.pdf', 'a/report.pdf'),
      ('a/song_copy2.mp3', 'b/song.mp3'),
      ('Music/bell.mp3', 'Ringtones/bell.mp3'),
      ('DCIM/tone.mp3', 'Alarms/tone.mp3'),
    ]) {
      expect(best([copy, original]), Uri.file('/s/$original'), reason: copy);
    }
    // A year in brackets is part of a name.
    expect(
      best(['a/Film (2019).mp4', 'longer/Film.mp4']),
      Uri.file('/s/a/Film (2019).mp4'),
    );
  });

  test('only photos and PDFs can be made smaller', () {
    bool can(String name) =>
        canShrink(LibraryFile(Uri.file('/x/$name'), FileDetails(name: name)));
    expect(['a.JPG', 'b.heic', 'c.pdf', 'd.webp'].map(can), everyElement(true));
    expect(['e.gif', 'f.mp4', 'g.txt'].map(can), everyElement(false));
  });

  for (final (size, way) in const [
    (Size(390, 844), 'the More tab'),
    (Size(1280, 900), 'the sidebar'),
    (Size(390, 844), 'Home under Storage'),
  ]) {
    testWidgets('Clean up opens from $way', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(PortaApp(pickFile: () async => null));
      await tester.pumpAndSettle();
      if (way == 'the More tab') {
        await tester.tap(find.text('More').last);
        await tester.pumpAndSettle();
      }
      if (way == 'Home under Storage') {
        await tester.scrollUntilVisible(
          find.text('See what takes up space'),
          400,
          scrollable: find.byType(Scrollable).first,
        );
      }
      final entry = find.text('Clean up').last;
      await tester.ensureVisible(entry);
      await tester.pumpAndSettle();
      await tester.tap(entry);
      await tester.pumpAndSettle();
      expect(find.byType(CleanUpHome), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
