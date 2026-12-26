import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/features/home/porta_sidebar.dart';
import 'package:porta/app/porta_app.dart';
import 'package:porta/features/audio/audio_services.dart';
import 'package:porta/features/audio/data/json_file.dart';
import 'package:porta/features/bin/bin.dart';
import 'package:porta/features/bin/bin_files.dart';
import 'package:porta/features/bin/bin_item.dart';
import 'package:porta/features/bin/bin_screen.dart';
import 'package:porta/features/bin/delete_files.dart';
import 'package:porta/features/documents/document_services.dart';
import 'package:porta/features/documents/domain/document_item.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/files/file_operations.dart';
import 'package:porta/features/home/home_data.dart';
import 'package:porta/features/images/image_services.dart';
import 'package:porta/features/library/folder_browser.dart';
import 'package:porta/features/library/local_library.dart';
import 'package:porta/features/video/domain/video_item.dart';
import 'package:porta/features/video/presentation/video_list_view.dart';
import 'package:porta/features/video/video_services.dart';

import 'support/fake_video.dart';

void main() {
  late Directory root;
  setUp(() => root = Directory.systemTemp.createTempSync('porta-bin-'));
  tearDown(() => root.deleteSync(recursive: true));

  Uri make(String name, {String folder = 'Files', String text = 'content'}) {
    final file = File('${root.path}/$folder/$name')
      ..createSync(recursive: true)
      ..writeAsStringSync(text);
    return file.absolute.uri;
  }

  bool exists(Uri file) => File.fromUri(file).existsSync();
  JsonFile list() =>
      JsonFile(() async => File('${root.path}/bin.json'), maxBytes: 1 << 20);

  test('shared storage and memory cards get a bin at their top', () {
    for (final (path, folder) in [
      ('/storage/emulated/0/Download/a/b.pdf', '/storage/emulated/0'),
      ('/storage/1A2B-3C4D/DCIM/b.jpg', '/storage/1A2B-3C4D'),
      ('/sdcard/Movies/b.mp4', '/sdcard'),
      // Any other place keeps the bin beside the file.
      ('/home/me/Docs/b.pdf', '/home/me/Docs'),
    ]) {
      expect(BinFiles.folderFor(path), '$folder/.porta-bin');
    }
  });

  group('files go in and come back', () {
    test('every kind of file, hidden, with its bytes and its type', () async {
      final bin = Bin();
      for (final name in ['a.pdf', 'b.jpg', 'c.mp4', 'd.mp3', 'e.zip']) {
        final file = make(name, text: name);
        final item = await bin.moveIn(file);
        expect(exists(file), isFalse);
        expect(item.stored.pathSegments.last, startsWith('.'));
        expect(item.stored.pathSegments.last, endsWith('-$name'));
        expect(File.fromUri(item.stored).readAsStringSync(), name);
        expect(BinFiles.holds(item.stored), isTrue);
      }
      expect(File('${root.path}/Files/.porta-bin/.nomedia').existsSync(), true);
      expect(bin.items.map((item) => item.category.name), [
        'documents',
        'audio',
        'videos',
        'images',
        'documents',
      ], reason: 'newest first');
      for (final item in bin.items) {
        expect(await bin.restore(item), item.original);
        expect(File.fromUri(item.original).readAsStringSync(), item.name);
      }
      expect(bin.items, isEmpty);
    });

    test('restore never overwrites a file that took the name', () async {
      final bin = Bin();
      final file = make('report.pdf', text: 'old');
      await bin.moveIn(file);
      make('report.pdf', text: 'new');
      final back = await bin.restore(bin.items.single);
      expect(back.pathSegments.last, 'report (restored).pdf');
      expect(File.fromUri(file).readAsStringSync(), 'new');
      expect(File.fromUri(back).readAsStringSync(), 'old');
    });

    test('names PORTA would refuse, and very long ones, survive', () async {
      final bin = Bin();
      for (final name in [
        'Part 1: what now? 100% #2.pdf',
        '${'é' * 120}.pdf', // 244 bytes: no room for the stamp in front
      ]) {
        final file = make(name);
        final item = await bin.moveIn(file);
        expect(item.stored.pathSegments.last, endsWith('.pdf'));
        expect(await bin.restore(item), file);
        expect(exists(file), isTrue);
      }
    }, skip: Platform.isWindows ? 'needs a POSIX file system' : false);

    test('a file from the system picker is refused', () async {
      await expectLater(
        Bin().moveIn(Uri.parse('content://provider/doc/1')),
        throwsA(isA<FileOperationException>()),
      );
    });
  });

  group('the list of what is in the bin', () {
    test('survives a restart', () async {
      final first = Bin(data: list());
      await first.load();
      await first.moveIn(make('a.pdf'), bytes: 7);
      final second = Bin(data: list());
      await second.load();
      expect(second.items.single.name, 'a.pdf');
      expect(second.items.single.bytes, 7);
      await second.restore(second.items.single);
      expect(exists(Uri.file('${root.path}/Files/a.pdf')), isTrue);
    });

    test('a damaged list is not written over, and no file is moved', () async {
      final saved = File('${root.path}/bin.json')..writeAsStringSync('{oops');
      final bin = Bin(data: list());
      await bin.load();
      final file = make('a.pdf');
      await expectLater(bin.moveIn(file), throwsA(isA<BinFailure>()));
      expect(exists(file), isTrue);
      expect(saved.readAsStringSync(), '{oops');
    });

    test('a move that fails leaves no entry behind', () async {
      final bin = Bin();
      final file = make('a.pdf');
      File('${root.path}/Files/.porta-bin').writeAsStringSync('in the way');
      await expectLater(
        bin.moveIn(file),
        throwsA(isA<FileOperationException>()),
      );
      expect(bin.items, isEmpty);
      expect(exists(file), isTrue);
    });

    test('an entry whose file never left is dropped, not the file', () async {
      final file = make('a.pdf');
      final forgotten = <Uri>[];
      final bin = Bin(data: list())
        ..follow(BinFollower(onForgotten: (uri) async => forgotten.add(uri)));
      final item = BinFiles.plan(file, at: DateTime(2020));
      await list().write({
        'items': [item.toJson()],
      });
      await bin.load();
      await bin.purgeExpired();
      expect(bin.items, isEmpty);
      expect(exists(file), isTrue);
      expect(forgotten, isEmpty);
    });
  });

  group('removing for good', () {
    test('happens by itself after 30 days, and not before', () async {
      final bin = Bin();
      final now = DateTime.now();
      final old = await bin.moveIn(
        make('old.pdf'),
        now: now.subtract(const Duration(days: 30, minutes: 1)),
      );
      final fresh = await bin.moveIn(
        make('fresh.pdf'),
        now: now.subtract(const Duration(days: 29)),
      );
      expect(await bin.purgeExpired(), 1);
      expect(exists(old.stored), isFalse);
      expect(exists(fresh.stored), isTrue);
      expect(bin.items.single.name, 'fresh.pdf');
    });

    test('files on storage that is not connected keep their entry', () async {
      final bin = Bin();
      final item = await bin.moveIn(make('a.pdf'), now: DateTime(2020));
      final folder = Directory('${root.path}/Files');
      final away = await folder.rename('${root.path}/Ejected');
      expect(await bin.purgeExpired(), 0);
      expect(bin.items, hasLength(1));
      await away.rename(folder.path);
      expect(await bin.purgeExpired(), 1);
      expect(exists(item.stored), isFalse);
    });

    test('what is known about a newer file in the old place stays', () async {
      final forgotten = <Uri>[];
      final bin = Bin()
        ..follow(BinFollower(onForgotten: (uri) async => forgotten.add(uri)));
      final a = make('a.pdf');
      final b = make('b.pdf');
      await bin.moveIn(a);
      await bin.moveIn(b);
      make('a.pdf', text: 'newer');
      await bin.removeForGood(bin.items);
      expect(forgotten, [b]);
      expect(exists(a), isTrue);
    });
  });

  test('a file already gone is tidied out of the lists', () async {
    final library = LocalLibrary();
    final file = LibraryFile(
      Uri.file('${root.path}/ghost.pdf'),
      const FileDetails(name: 'ghost.pdf'),
    );
    await library.toggleFavorite(file);
    final bin = Bin();
    final outcome = await removeFiles(bin, library, [FileToDelete.of(file)]);
    expect((outcome.done, outcome.gone), (0, 1));
    expect(library.favorites, isEmpty);
    expect(bin.items, isEmpty);
  });

  group('each workspace keeps up, wherever a file is deleted', () {
    test('Documents', () async {
      final bin = Bin();
      final services = DocumentServices.inMemory(bin: bin);
      addTearDown(services.dispose);
      final store = services.store;
      final file = make('a.pdf');
      Future<void> read(Uri reference) => store.savePosition(
        reference,
        ReadingPosition(
          unit: PositionUnit.page,
          index: 4,
          total: 9,
          updated: DateTime(2026),
        ),
      );
      await store.setSavePositions(true);
      await read(file);
      await bin.moveIn(file);
      make('a.pdf');
      final back = await bin.restore(bin.items.single);
      expect(store.position(back)?.index, 4, reason: 'follows the new name');
      await bin.moveIn(back);
      await bin.removeForGood(bin.items);
      expect(store.position(back), isNull);
    });

    test('Videos', () async {
      final bin = Bin();
      final video = VideoServices.inMemory(bin: bin);
      addTearDown(video.dispose);
      final store = video.store;
      final uri = make('clip.mp4');
      final file = LibraryFile(uri, const FileDetails(name: 'clip.mp4'));
      await store.recordWatch(file);
      await store.savePosition(
        uri,
        const Duration(minutes: 1),
        const Duration(minutes: 5),
      );
      final id = await store.createPlaylist('Trip');
      await store.addToPlaylist(id, [file]);

      await bin.moveIn(uri);
      expect(store.positions, isEmpty, reason: 'not in Continue watching');
      expect(store.history, isEmpty);
      expect(store.position(uri), isNotNull, reason: 'kept for Restore');

      make('clip.mp4');
      final back = await bin.restore(bin.items.single);
      expect(store.positions.keys, [back]);
      expect(store.history.single.file.details.name, 'clip (restored).mp4');
      expect(store.playlist(id)!.entries.single.reference, back);

      await bin.deleteForGood(back);
      expect(store.position(back), isNull);
      expect(store.history, isEmpty);
      expect(store.record(back), isNull);
      expect(store.playlist(id)!.entries, isEmpty);
    });
  });

  test('a deleted video leaves the play queue', () async {
    final video = VideoServices.inMemory(createSession: FakeVideoSession.new);
    addTearDown(video.dispose);
    final items = [
      for (final name in ['a.mp4', 'b.mp4'])
        VideoItem.fromLibraryFile(
          LibraryFile(make(name), FileDetails(name: name)),
        ),
    ];
    await video.playback.playItems(items);
    await video.bin.moveIn(items.first.reference);
    expect(video.playback.queue.entries.map((entry) => entry.track.reference), [
      items.last.reference,
    ]);
  });

  test('Home does not offer to continue a file in the bin', () async {
    final bin = Bin();
    final audio = AudioServices.inMemory(bin: bin);
    final video = VideoServices.inMemory(bin: bin);
    final documents = DocumentServices.inMemory(bin: bin);
    final images = ImageServices.inMemory(bin: bin);
    addTearDown(video.dispose);
    addTearDown(documents.dispose);
    addTearDown(images.dispose);
    final file = make('talk.mp3');
    await audio.store.savePosition(file, const Duration(minutes: 3));
    final home = HomeData(
      library: LocalLibrary(),
      audio: audio,
      video: video,
      documents: documents,
      images: images,
    );
    expect(home.continueEntries(), hasLength(1));
    await bin.moveIn(file);
    expect(home.continueEntries(), isEmpty);
    await bin.restore(bin.items.single);
    expect(home.continueEntries(), hasLength(1));
  });

  // Real file work finishes outside the test's fake clock.
  Future<void> settle(WidgetTester tester, bool Function() until) async {
    for (var i = 0; i < 120 && !until(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(until(), isTrue);
  }

  void phone(WidgetTester tester, [Size size = const Size(412, 915)]) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  Future<Bin> openWithThree(WidgetTester tester, {Size? size}) async {
    phone(tester, size ?? const Size(412, 915));
    final bin = Bin();
    await tester.runAsync(() async {
      for (final name in ['paper.pdf', 'photo.jpg', 'clip.mp4']) {
        await bin.moveIn(make(name), bytes: 2048);
      }
    });
    await tester.pumpWidget(MaterialApp(home: BinScreen(bin: bin)));
    await tester.pumpAndSettle();
    return bin;
  }

  group('the Bin screen', () {
    testWidgets('lists every type together, and by type', (tester) async {
      await openWithThree(tester);
      for (final name in ['paper.pdf', 'photo.jpg', 'clip.mp4']) {
        expect(find.text(name), findsOneWidget);
      }
      expect(find.textContaining('From Files'), findsNWidgets(3));
      await tester.tap(find.widgetWithText(ChoiceChip, 'Images'));
      await tester.pumpAndSettle();
      expect(find.text('photo.jpg'), findsOneWidget);
      expect(find.text('paper.pdf'), findsNothing);
    });

    testWidgets('groups files by the day they were deleted, newest first', (
      tester,
    ) async {
      phone(tester);
      final bin = Bin();
      final now = DateTime.now();
      DateTime ago(int days) => DateTime(now.year, now.month, now.day - days);
      await tester.runAsync(() async {
        // Not added in order of age.
        await bin.moveIn(make('week.pdf'), now: ago(7));
        await bin.moveIn(make('today.pdf'), now: now);
        await bin.moveIn(make('last.pdf'), now: ago(29));
        await bin.moveIn(make('yesterday.jpg'), now: ago(1));
        await bin.moveIn(
          make('later.mp3'),
          now: ago(7).add(const Duration(hours: 9)),
        );
      });
      await tester.pumpWidget(MaterialApp(home: BinScreen(bin: bin)));
      await tester.pumpAndSettle();
      final expected = [
        'Today',
        'today.pdf',
        'Yesterday',
        'yesterday.jpg',
        '23 days left',
        'later.mp3',
        'week.pdf',
        '1 day left',
        'last.pdf',
      ];
      final tops = [
        for (final text in expected) tester.getTopLeft(find.text(text)).dy,
      ];
      expect(tops, [...tops]..sort());
      expect(find.text('30 days left'), findsOneWidget);
      expect(find.text('29 days left'), findsOneWidget);
    });

    testWidgets('a filtered delete leaves the other types', (tester) async {
      final bin = await openWithThree(tester);
      await tester.tap(find.widgetWithText(ChoiceChip, 'Images'));
      await tester.pumpAndSettle();
      expect(find.text('Empty bin'), findsNothing);
      await tester.tap(find.text('Delete 1'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete for good'));
      await settle(tester, () => bin.items.length == 2);
      expect(bin.items.map((item) => item.name), ['clip.mp4', 'paper.pdf']);
    });

    testWidgets('restores one file', (tester) async {
      final bin = await openWithThree(tester);
      await tester.tap(find.byTooltip('Restore paper.pdf'));
      await settle(tester, () => bin.items.length == 2);
      expect(exists(Uri.file('${root.path}/Files/paper.pdf')), isTrue);
      expect(find.text('Restored “paper.pdf”.'), findsOneWidget);
    });

    testWidgets('fits a phone held sideways', (tester) async {
      await openWithThree(tester, size: const Size(740, 360));
      expect(tester.takeException(), isNull);
      expect(find.text('Empty bin'), findsOneWidget);
    });
  });

  testWidgets('More leads to the bin on a phone', (tester) async {
    phone(tester);
    await tester.pumpWidget(PortaApp(pickFile: () async => null));
    await tester.pumpAndSettle();
    await tester.tap(find.text('More').last);
    await tester.pumpAndSettle();
    final entry = find.widgetWithText(ListTile, 'Bin');
    await tester.ensureVisible(entry);
    await tester.pumpAndSettle();
    await tester.tap(entry);
    await tester.pumpAndSettle();
    expect(find.textContaining('The bin is empty'), findsOneWidget);
  });

  testWidgets('starting PORTA clears files older than 30 days', (tester) async {
    phone(tester);
    final audio = AudioServices.inMemory();
    final item = await tester.runAsync(
      () => audio.bin.moveIn(make('old.pdf'), now: DateTime(2020)),
    );
    await tester.pumpWidget(PortaApp(pickFile: () async => null, audio: audio));
    await settle(tester, () => audio.bin.items.isEmpty);
    expect(exists(item!.stored), isFalse);
  });

  testWidgets('the sidebar leads to the bin on a wide screen', (tester) async {
    phone(tester, const Size(1280, 900));
    await tester.pumpWidget(PortaApp(pickFile: () async => null));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(PortaSidebar),
        matching: find.text('Bin'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('The bin is empty'), findsOneWidget);
  });

  testWidgets('a video can be deleted from its menu', (tester) async {
    phone(tester);
    final video = VideoServices.inMemory();
    addTearDown(video.dispose);
    video.library(library: LocalLibrary());
    final uri = make('clip.mp4');
    final item = VideoItem.fromLibraryFile(
      LibraryFile(uri, const FileDetails(name: 'clip.mp4')),
    );
    await tester.pumpWidget(
      VideoScope(
        services: video,
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showVideoActions(context, item),
                child: const Text('menu'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('menu'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Delete…'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete…'));
    await tester.pumpAndSettle();
    expect(find.text('Delete this video?'), findsOneWidget);
    await tester.tap(find.text('Move to bin'));
    await settle(tester, () => !exists(uri));
    expect(video.bin.items.single.name, 'clip.mp4');
  });

  testWidgets('Browse never shows the bin folder', (tester) async {
    phone(tester);
    BrowserEntry entry(String name, {bool directory = false}) => BrowserEntry(
      LibraryFile(Uri.file('/x/$name'), FileDetails(name: name)),
      directory: directory,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: BrowserFolderPage(
          path: [entry('x', directory: true)],
          open: (_) async {},
          onBatch: (_) async => false,
          list: (_) async => [
            entry('.porta-bin', directory: true),
            entry('seen.pdf'),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('seen.pdf'), findsOneWidget);
    expect(find.text('.porta-bin'), findsNothing);
  });

  test('entries keep 30 days', () => expect(BinItem.keepDays, 30));
}
