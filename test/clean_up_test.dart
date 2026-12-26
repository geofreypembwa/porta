import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/app/porta_app.dart';
import 'package:porta/features/bin/bin.dart';
import 'package:porta/features/cleanup/clean_up_data.dart';
import 'package:porta/features/cleanup/clean_up_home.dart';
import 'package:porta/features/cleanup/large_files_screen.dart';
import 'package:porta/features/device_library/device_library.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/library/local_library.dart';

void main() {
  late Directory root;
  setUp(() => root = Directory.systemTemp.createTempSync('porta-cleanup'));
  tearDown(() => root.deleteSync(recursive: true));

  LibraryFile file(String name, int bytes) {
    final file = File('${root.path}/$name')..writeAsBytesSync(Uint8List(bytes));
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
    expect(find.byType(LargeFilesScreen), findsOneWidget);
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
