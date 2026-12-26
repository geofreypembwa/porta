import 'dart:async';
import 'dart:io';

import 'package:porta/features/audio/domain/audio_track.dart';
import 'package:porta/features/continue/continue_actions.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:porta/features/audio/data/json_file.dart';
import 'package:porta/features/audio/audio_services.dart';
import 'package:porta/features/audio/data/queue_memory.dart';
import 'package:porta/features/audio/playback/android_media_session.dart';
import 'package:porta/features/documents/document_services.dart';
import 'package:porta/features/home/home_data.dart';
import 'package:porta/features/images/image_services.dart';
import 'package:porta/features/library/local_library.dart';
import 'package:porta/features/video/video_services.dart';
import 'package:porta/features/media/play_queue.dart';

import 'audio_controller_test.dart' show Harness, settle, song;

void main() {
  late Directory folder;
  late JsonFile file;
  final songs = [song('one.mp3'), song('two.mp3'), song('three.mp3')];

  setUp(() {
    folder = Directory.systemTemp.createTempSync('porta-queue');
    file = JsonFile(
      () async => File('${folder.path}/queue.json'),
      maxBytes: 1 << 20,
    );
  });
  tearDown(() async {
    await file.idle;
    folder.deleteSync(recursive: true);
  });

  /// One session of PORTA, remembering through the same file.
  Future<(Harness, QueueMemory)> session({
    Set<String> gone = const {},
    Set<String> binned = const {},
  }) async {
    final h = Harness();
    final memory = QueueMemory(
      h.controller,
      file,
      exists: (reference) async => !gone.contains(reference.pathSegments.last),
      isAway: (reference) => binned.contains(reference.pathSegments.last),
    );
    await memory.restore();
    addTearDown(() {
      memory.dispose();
      h.controller.dispose();
    });
    return (h, memory);
  }

  Future<void> listen({int start = 1, bool shuffle = false}) async {
    final (h, memory) = await session();
    await h.controller.playTracks(
      songs,
      start: start,
      shuffle: shuffle,
      sourceLabel: 'Road',
    );
    await settle();
    h.controller.queue.repeat = QueueRepeat.all;
    await h.controller.seek(const Duration(seconds: 42));
    await h.controller.pause();
    await memory.save();
    await file.idle;
    memory.dispose();
  }

  test('the queue, song and second come back paused', () async {
    await listen();
    final (h, _) = await session();
    final controller = h.controller;
    expect(controller.queue.entries.map((e) => e.track.filename), [
      'one.mp3',
      'two.mp3',
      'three.mp3',
    ]);
    expect(controller.track?.filename, 'two.mp3');
    expect(controller.state.position, const Duration(seconds: 42));
    expect(controller.queue.repeat, QueueRepeat.all);
    expect(controller.queue.sourceLabel, 'Road');
    // Nothing is loaded until Play, so nothing sounds and nothing is shown.
    expect(controller.waiting, isTrue);
    expect(controller.playing, isFalse);
    expect(h.players, isEmpty);
    expect(h.opened, isEmpty);

    await controller.play();
    await settle();
    expect(controller.waiting, isFalse);
    expect(controller.playing, isTrue);
    // A short song too continues where it was.
    expect(h.player.seeks, [const Duration(seconds: 42)]);
  });

  test('a restored queue shows no notification until Play', () async {
    await listen();
    final (h, _) = await session();
    final notification = PortaMediaSession(h.controller);
    addTearDown(notification.detach);
    await settle();
    expect(notification.mediaItem.value, isNull);
    expect(notification.activeKind, isNull);
    await h.controller.play();
    await settle();
    expect(notification.mediaItem.value, isNotNull);
  });

  test('swiping PORTA away keeps the queue', () async {
    final (h, memory) = await session();
    await h.controller.playTracks(songs, start: 1);
    await settle();
    await h.controller.pause();
    final notification = PortaMediaSession(h.controller)
      ..keepQueue = memory.keepThrough;
    addTearDown(notification.detach);
    await notification.onTaskRemoved();
    await settle();
    // The app saves once more as it leaves.
    await memory.save();
    await file.idle;
    expect(h.controller.active, isFalse);
    expect((await file.read())['tracks'], hasLength(3));
  });

  test('a song not there for now is not forgotten', () async {
    await listen();
    final (h, memory) = await session(gone: {'one.mp3', 'two.mp3'});
    expect(h.controller.queue.length, 1);
    h.controller.store.setRememberQueue(true);
    await settle();
    await memory.save();
    await file.idle;
    expect((await file.read())['tracks'], hasLength(3));
    // Once something plays, the queue is what is remembered.
    await h.controller.play();
    await settle();
    await memory.save();
    await file.idle;
    expect((await file.read())['tracks'], hasLength(1));
  });

  test('Home offers the paused queue with its place in it', () async {
    await listen();
    final (h, _) = await session();
    final audio = AudioServices(store: h.store, controller: h.controller);
    final library = LocalLibrary();
    final video = VideoServices.inMemory();
    final documents = DocumentServices.inMemory();
    addTearDown(() {
      library.dispose();
      video.dispose();
      documents.dispose();
    });
    // A long recording's own position must not show a second card for it.
    await h.store.savePosition(songs[1].reference, const Duration(minutes: 12));
    HomeData home() => HomeData(
      library: library,
      audio: audio,
      video: video,
      documents: documents,
      images: ImageServices.inMemory(),
    );
    final entry = home().continueEntries().single;
    expect((entry.title, entry.detail), ('two', '2 of 3'));
    await h.controller.play();
    await settle();
    // Once it plays, the mini player is enough.
    expect(
      home().continueEntries().map((e) => e.detail),
      isNot(contains('2 of 3')),
    );
  });

  testWidgets('removing the queue card spares music started since', (
    tester,
  ) async {
    final h = Harness();
    addTearDown(h.controller.dispose);
    final audio = AudioServices(store: h.store, controller: h.controller);
    final library = LocalLibrary();
    final video = VideoServices.inMemory();
    final documents = DocumentServices.inMemory();
    addTearDown(() {
      library.dispose();
      video.dispose();
      documents.dispose();
    });
    h.controller.restore(songs, index: 1, position: Duration.zero);
    final entry = HomeData(
      library: library,
      audio: audio,
      video: video,
      documents: documents,
      images: ImageServices.inMemory(),
    ).continueEntries().single;
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (c) {
              context = c;
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    ContinueActions(
      source: ContinueSource(audio: audio),
      open: (_) async {},
    ).remove(context, [entry], 'Removed.');
    await tester.pumpAndSettle();
    unawaited(h.controller.playTracks(songs, start: 2));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 9));
    await tester.pumpAndSettle();
    expect(h.controller.queue.length, 3);
    expect(h.controller.playing, isTrue);
  });

  test('seeking before Play moves where it will start', () async {
    await listen();
    final (h, _) = await session();
    await h.controller.seek(const Duration(seconds: 7));
    expect(h.controller.state.position, const Duration(seconds: 7));
    await h.controller.play();
    await settle();
    expect(h.player.seeks, [const Duration(seconds: 7)]);
  });

  test('shuffle can still be turned off after a restart', () async {
    await listen(shuffle: true);
    final (h, _) = await session();
    expect(h.controller.queue.shuffled, isTrue);
    h.controller.queue.setShuffle(false);
    expect(h.controller.queue.entries.map((e) => e.track.filename), [
      'one.mp3',
      'two.mp3',
      'three.mp3',
    ]);
    expect(h.controller.track?.filename, 'two.mp3');
  });

  test('missing and binned songs are left out', () async {
    await listen();
    final (h, _) = await session(gone: {'one.mp3'});
    expect(h.controller.queue.length, 2);
    expect(h.controller.track?.filename, 'two.mp3');
    expect(h.controller.state.position, const Duration(seconds: 42));

    final (other, _) = await session(binned: {'two.mp3'});
    expect(other.controller.track?.filename, 'three.mp3');
    // The second belonged to the song that is gone.
    expect(other.controller.state.position, Duration.zero);
  });

  test('a Haven or outside file is never written', () async {
    await listen();
    final (h, memory) = await session();
    for (final scheme in ['porta-private', 'porta-selection']) {
      await h.controller.playTracks([song('secret.mp3', scheme: scheme)]);
      await settle();
      await memory.save();
      await file.idle;
      final written = File('${folder.path}/queue.json').readAsStringSync();
      expect(written, '{}', reason: scheme);
    }
  });

  test('an outside file slotted in does not cost the queue', () async {
    await listen();
    final (h, memory) = await session();
    final outside = song('secret.mp3', scheme: 'porta-selection');
    h.controller.queue.playNext([outside]);
    await h.controller.jumpTo(h.controller.queue.index + 1);
    await settle();
    await memory.save();
    await file.idle;
    final written = await file.read();
    expect(written['tracks'], hasLength(3));
  });

  test('tags read since the queue was saved are shown after restart', () async {
    await listen();
    final h = Harness();
    h.store.saveTags(
      songs[1].reference,
      signature: '1:1',
      tags: const AudioTags(title: 'Blue Road', artist: 'Mira'),
      duration: const Duration(minutes: 4),
    );
    final memory = QueueMemory(h.controller, file, exists: (_) async => true);
    await memory.restore();
    addTearDown(() {
      memory.dispose();
      h.controller.dispose();
    });
    final track = h.controller.track!;
    expect((track.title, track.artist), ('Blue Road', 'Mira'));
    expect(track.duration, const Duration(minutes: 4));
  });

  test('stopping or turning the setting off forgets the queue', () async {
    await listen();
    var (h, _) = await session();
    await h.controller.stop();
    await settle();
    await file.idle;
    (h, _) = await session();
    expect(h.controller.active, isFalse);

    await listen();
    (h, _) = await session();
    await h.controller.store.setRememberQueue(false);
    await settle();
    await file.idle;
    (h, _) = await session();
    expect(h.controller.active, isFalse);
  });

  test('a damaged file is ignored', () async {
    File('${folder.path}/queue.json').writeAsStringSync('not json');
    final (h, _) = await session();
    expect(h.controller.active, isFalse);
  });
}
