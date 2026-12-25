import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/features/audio/audio_services.dart';
import 'package:porta/features/audio/data/audio_store.dart';
import 'package:porta/features/audio/domain/audio_track.dart';
import 'package:porta/features/bin/bin.dart';
import 'package:porta/features/device_library/device_library.dart';
import 'package:porta/features/documents/data/document_notes.dart';
import 'package:porta/features/documents/document_services.dart';
import 'package:porta/features/documents/domain/document_item.dart';
import 'package:porta/features/files/file_actions.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/library/local_library.dart';
import 'package:porta/features/video/domain/video_item.dart';
import 'package:porta/features/video/video_services.dart';

import 'support/fake_video.dart';

/// Renaming or moving a file from Browse, Recent or any other screen keeps
/// what every workspace knows about it.
void main() {
  late Directory from;
  late Directory to;
  late Bin bin;
  late AudioServices audio;
  late VideoServices video;
  late DocumentServices documents;
  late LocalLibrary library;
  var reloads = 0;

  setUp(() {
    from = Directory.systemTemp.createTempSync('porta-moved-');
    to = Directory.systemTemp.createTempSync('porta-moved-to-');
    bin = Bin();
    audio = AudioServices.inMemory(bin: bin);
    video = VideoServices.inMemory(bin: bin);
    documents = DocumentServices.inMemory(bin: bin);
    library = LocalLibrary();
    reloads = 0;
  });

  tearDown(() {
    audio.controller.dispose();
    video.dispose();
    documents.dispose();
    from.deleteSync(recursive: true);
    to.deleteSync(recursive: true);
  });

  LibraryFile make(String name) {
    final file = File('${from.path}/$name')..writeAsStringSync('of $name');
    return LibraryFile(file.uri, FileDetails(name: name, byteLength: 9));
  }

  FileActionHost host() => FileActionHost(
    library: library,
    bin: bin,
    onOpen: (_) {},
    onChanged: () => reloads++,
    chooseFolder: (_) async => to.path,
  );

  /// Everything each workspace keeps about its file.
  Future<void> remember(
    LibraryFile song,
    LibraryFile film,
    LibraryFile paper,
  ) async {
    await library.toggleFavorite(song);
    await audio.store.savePosition(song.reference, const Duration(seconds: 42));
    final mix = await audio.store.createPlaylist('Mix');
    await audio.store.addToPlaylist(mix, [song]);

    await video.store.savePosition(
      film.reference,
      const Duration(minutes: 5),
      const Duration(minutes: 50),
    );
    final evening = await video.store.createPlaylist('Evening');
    await video.store.addToPlaylist(evening, [film]);

    await documents.store.savePosition(
      paper.reference,
      ReadingPosition(
        unit: PositionUnit.page,
        index: 4,
        total: 10,
        updated: DateTime(2026),
        name: paper.details.name,
      ),
    );
    await documents.notes.add(paper.reference, [
      DocumentMark(kind: MarkKind.note, page: 1),
    ]);
  }

  void expectKept(Uri song, Uri film, Uri paper) {
    expect(library.favorites.single.reference, song);
    expect(audio.store.position(song), const Duration(seconds: 42));
    final inMix = audio.store.playlists.single.entries.single;
    expect(inMix.reference, song);
    expect(inMix.details.name, song.pathSegments.last);
    expect(video.store.position(film)?.position, const Duration(minutes: 5));
    expect(video.store.playlists.single.entries.single.reference, film);
    expect(documents.store.position(paper)?.index, 4);
    expect(documents.notes.marksFor(paper), hasLength(1));
  }

  Future<BuildContext> page(WidgetTester tester) async {
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (inner) {
              context = inner;
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    return context;
  }

  testWidgets('moving keeps playlists, positions and notes', (tester) async {
    final files = [make('a.mp3'), make('b.mp4'), make('c.pdf')];
    final context = await page(tester);
    await tester.runAsync(() async {
      await remember(files[0], files[1], files[2]);
      await transferFiles(context, files, host(), move: true);
    });
    await tester.pump();

    expectKept(
      Uri.file('${to.path}/a.mp3'),
      Uri.file('${to.path}/b.mp4'),
      Uri.file('${to.path}/c.pdf'),
    );
    expect(from.listSync(), isEmpty);
    expect(
      find.text(
        'Moved 3 files to ${to.uri.pathSegments[to.uri.pathSegments.length - 2]}.',
      ),
      findsOneWidget,
    );
    expect(reloads, 1);
  });

  testWidgets('renaming keeps playlists, positions and notes', (tester) async {
    final files = [make('a.mp3'), make('b.mp4'), make('c.pdf')];
    final context = await page(tester);
    await tester.runAsync(() => remember(files[0], files[1], files[2]));
    for (final file in files) {
      final name = 'new ${file.details.name}';
      var done = false;
      unawaited(renameFile(context, file, host()).then((_) => done = true));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), name);
      await tester.tap(find.text('Rename'));
      await tester.pumpAndSettle();
      // Real file work only finishes outside the test's own clock.
      for (var i = 0; !done && i < 120; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump();
      }
      expect(done, isTrue, reason: 'renaming ${file.details.name} finished');
    }
    expectKept(
      Uri.file('${from.path}/new a.mp3'),
      Uri.file('${from.path}/new b.mp4'),
      Uri.file('${from.path}/new c.pdf'),
    );
  });

  testWidgets('a file that cannot be moved keeps everything as it was', (
    tester,
  ) async {
    final files = [make('a.mp3'), make('b.mp4'), make('c.pdf')];
    final context = await page(tester);
    await tester.runAsync(() async {
      await remember(files[0], files[1], files[2]);
      // Every name is taken there, and nothing is ever overwritten.
      for (final file in files) {
        File('${to.path}/${file.details.name}').writeAsStringSync('another');
      }
      await transferFiles(context, files, host(), move: true);
    });
    await tester.pump();
    expect(from.listSync(), hasLength(3));
    expect(File('${to.path}/a.mp3').readAsStringSync(), 'another');
    expectKept(files[0].reference, files[1].reference, files[2].reference);
    expect(find.textContaining('Moved 0 of 3.'), findsOneWidget);
  });

  test('the queue follows before the music library has loaded', () async {
    final file = make('a.mp3');
    final track = AudioTrack.fromLibraryFile(file);
    audio.controller.queue.replace([track]);
    final moved = Uri.file('${to.path}/z.mp3');
    expect(audio.loadedLibrary, isNull);
    expect(await bin.announceMoved(file.reference, moved), isTrue);
    expect(audio.controller.queue.entries.single.track.reference, moved);
    expect(audio.controller.queue.entries.single.track.filename, 'z.mp3');
  });

  test('a playing video keeps playing and saves its new place', () async {
    final file = make('b.mp4');
    final sessions = <FakeVideoSession>[];
    final services = VideoServices.inMemory(
      bin: bin,
      createSession: (file, decoder) {
        final session = FakeVideoSession(file, decoder);
        sessions.add(session);
        return session;
      },
    );
    addTearDown(services.dispose);
    final item = VideoItem.fromLibraryFile(file);
    await services.playback.playItems([item]);
    await pumpEventQueue();
    expect(sessions, hasLength(1));

    final moved = Uri.file('${to.path}/z.mp4');
    expect(await bin.announceMoved(file.reference, moved), isTrue);
    expect(services.playback.item?.reference, moved);
    expect(services.playback.item?.filename, 'z.mp4');
    expect(sessions.single.disposed, isFalse, reason: 'it plays on');

    sessions.single.advance(const Duration(minutes: 3));
    await services.playback.pause();
    await services.playback.stop();
    await pumpEventQueue();
    expect(services.store.position(file.reference), isNull);
    expect(
      services.store.position(moved)?.position,
      const Duration(minutes: 3),
    );
  });

  test('one list that cannot be saved never stops the others', () async {
    final file = make('b.mp4');
    final heard = <Uri>[];
    final sharing = Bin()
      ..follow(
        BinFollower(onMoved: (_, _) async => throw const AudioStoreFailure()),
      )
      ..follow(BinFollower(onMoved: (_, to) async => heard.add(to)));
    final moved = Uri.file('${to.path}/b.mp4');
    expect(await sharing.announceMoved(file.reference, moved), isFalse);
    expect(heard, [moved]);
    // Nothing happened when a name did not change.
    expect(await sharing.announceMoved(moved, moved), isTrue);
    expect(heard, [moved]);
  });

  testWidgets('Android looks for moved files once, before lists reload', (
    tester,
  ) async {
    final files = [make('a.mp3'), make('b.mp4')];
    final calls = <String>[];
    const channel = MethodChannel('porta/test_moved');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'deviceIndexForget') calls.add('forget');
      if (call.method == 'deviceIndexStart') calls.add('scan');
      return {'access': 'granted', 'counts': <String, int>{}};
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    bin.device = DeviceLibrary(android: true, channel: channel);
    addTearDown(bin.device!.dispose);
    final context = await page(tester);
    await tester.runAsync(() async {
      await transferFiles(
        context,
        files,
        FileActionHost(
          library: library,
          bin: bin,
          onOpen: (_) {},
          onChanged: () => calls.add('reload'),
          chooseFolder: (_) async => to.path,
        ),
        move: true,
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pump();
    expect(calls, ['forget', 'forget', 'scan', 'reload']);
  });
}
