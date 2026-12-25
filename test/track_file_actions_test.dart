import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:porta/features/audio/audio_services.dart';
import 'package:porta/features/bin/bin.dart';
import 'package:porta/features/device_library/device_library.dart';
import 'package:porta/features/audio/data/audio_library.dart';
import 'package:porta/features/audio/data/audio_store.dart';
import 'package:porta/features/audio/data/json_file.dart';
import 'package:porta/features/audio/domain/audio_track.dart';
import 'package:porta/features/audio/domain/lyrics.dart';
import 'package:porta/features/audio/domain/tag_reader.dart';
import 'package:porta/features/audio/playback/audio_controller.dart';
import 'package:porta/features/audio/presentation/track_file_actions.dart';
import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/files/file_actions.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/files/file_operations.dart';
import 'package:porta/features/library/local_library.dart';

import 'support/fake_audio.dart';
import 'support/test_file_access.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('porta-files-');
  });
  tearDown(() => root.delete(recursive: true));

  Future<AudioTrack> makeSong(String name, {String folder = 'Music'}) async {
    final directory = Directory('${root.path}/$folder');
    await directory.create(recursive: true);
    final file = File('${directory.path}/$name');
    await file.writeAsBytes(List.filled(2048, 7));
    return AudioTrack(
      reference: file.absolute.uri,
      details: FileDetails(name: name, byteLength: 2048),
      folder: directory.path,
      tags: AudioTags(title: name.replaceAll('.mp3', ''), artist: 'The Band'),
    );
  }

  /// What a real scan of the music folder finds: [songs] still in place, and
  /// files with a new name.
  Stream<AudioTrack> onDisk(List<AudioTrack> songs) async* {
    final known = {for (final song in songs) song.reference: song};
    for (final file in Directory('${root.path}/Music').listSync()) {
      if (file is! File) continue;
      yield known[file.absolute.uri] ??
          AudioTrack(
            reference: file.absolute.uri,
            details: FileDetails(name: file.uri.pathSegments.last),
            folder: file.parent.path,
          );
    }
  }

  Future<Uri> renameSong(
    AudioTrack song,
    String name, [
    AudioServices? audio,
  ]) async {
    final services = audio ?? AudioServices.inMemory();
    final (renamed, _) = await renameFileTo(
      song.libraryFile,
      name,
      trackActionHost(services),
    );
    return renamed.reference;
  }

  group('the bin', () {
    test('a song in the bin never appears in the library', () async {
      final song = await makeSong('Morning.mp3');
      final item = await Bin().moveIn(song.reference);
      final store = AudioStore();
      final library = AudioLibrary(
        store: store,
        library: LocalLibrary(),
        source: AudioLibrarySource.musicFolders,
        readTags: (path, {artwork = false}) async => ParsedAudio.empty,
        folderExists: (folder) async => true,
        // A scan that walks hidden folders finds the file in the bin.
        listFolder: (folder) => Stream.fromIterable([
          AudioTrack(
            reference: item.stored,
            details: const FileDetails(name: 'Morning.mp3'),
          ),
        ]),
      );
      await store.addMusicFolder('${root.path}/Music');
      await library.reload();
      expect(library.tracks, isEmpty);
    });

    test('a song PORTA cannot reach by path is not changed', () async {
      final song = AudioTrack(
        reference: Uri.parse('content://media/external/audio/media/9'),
        details: const FileDetails(name: 'Phone.mp3'),
      );
      expect(FileOperations.canModify(song.reference), isFalse);
    });
  });

  group('renaming', () {
    test('keeps the extension and refuses a taken or bad name', () async {
      final song = await makeSong('Morning.mp3');
      final taken = await makeSong('Evening.mp3');

      final renamed = await renameSong(song, 'Sunrise');
      expect(renamed.pathSegments.last, 'Sunrise.mp3');
      expect(await File.fromUri(song.reference).exists(), isFalse);
      expect(await File.fromUri(renamed).exists(), isTrue);

      // Typing the extension does not double it.
      final again = await renameSong(
        AudioTrack(
          reference: renamed,
          details: const FileDetails(name: 'Sunrise.mp3'),
        ),
        'Dawn.MP3',
      );
      expect(again.pathSegments.last, 'Dawn.MP3');

      await expectLater(
        renameSong(taken, 'Dawn'),
        completes,
        reason: 'a different folder name is fine',
      );
      final other = await makeSong('Other.mp3');
      await expectLater(
        renameSong(other, 'Dawn'),
        throwsA(
          isA<FileOperationException>().having(
            (e) => e.failure,
            'failure',
            FileOperationFailure.exists,
          ),
        ),
      );
      await expectLater(
        renameSong(other, 'a/b'),
        throwsA(isA<FileOperationException>()),
      );
      expect(
        await File.fromUri(other.reference).exists(),
        isTrue,
        reason: 'a refused rename leaves the file',
      );
    });
  });

  group('with the app around it', () {
    late AudioServices audio;
    late AudioLibrary library;
    late AudioTrack a;
    late AudioTrack b;
    late AudioTrack c;

    setUp(() async {
      a = await makeSong('Alpha.mp3');
      b = await makeSong('Bravo.mp3');
      c = await makeSong('Charlie.mp3');
      final store = AudioStore();
      audio = AudioServices(
        store: store,
        controller: AudioController(
          store: store,
          open: (track) async => SelectedFile(
            details: track.details,
            access: TestFileAccess(Uint8List(0)),
            reference: track.reference,
          ),
          createPlayer: FakePlayer.new,
        ),
      );
      library = AudioLibrary(
        store: store,
        library: LocalLibrary(),
        source: AudioLibrarySource.musicFolders,
        readTags: (path, {artwork = false}) async => ParsedAudio.empty,
        folderExists: (folder) async => true,
        listFolder: (folder) => onDisk([a, b, c]),
      );
      audio.useLibrary(library);
      await store.addMusicFolder('${root.path}/Music');
      await library.reload();
    });

    test(
      'moving to the bin removes the song everywhere and keeps its data',
      () async {
        await audio.store.savePosition(
          b.reference,
          const Duration(seconds: 42),
        );
        final id = await audio.store.createPlaylist('Mix');
        await audio.store.addToPlaylist(id, [b.libraryFile]);
        await audio.controller.playTracks([a, b, c], start: 0);
        expect(library.tracks, hasLength(3));

        final outcome = await moveTracksToBin(audio, [b]);
        expect(outcome.done, 1);
        expect(outcome.problem, isNull);
        expect(
          library.tracks.map((t) => t.reference),
          isNot(contains(b.reference)),
        );
        expect(audio.controller.queue.entries.map((e) => e.track.reference), [
          a.reference,
          c.reference,
        ]);
        expect(await File.fromUri(b.reference).exists(), isFalse);
        expect(audio.bin.items.single.original, b.reference);
        expect(audio.bin.isBinned(b.reference), isTrue);
        // What PORTA knew is kept, so Restore brings everything back.
        expect(audio.store.position(b.reference), const Duration(seconds: 42));
        expect(audio.store.playlists.single.entries, hasLength(1));

        await audio.bin.restore(audio.bin.items.single);
        expect(await File.fromUri(b.reference).exists(), isTrue);
        expect(audio.bin.items, isEmpty);
        expect(audio.store.position(b.reference), const Duration(seconds: 42));
      },
    );

    test('deleting the playing song moves on to the next one', () async {
      await audio.controller.playTracks([a, b, c], start: 1);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(audio.controller.track, b);
      await moveTracksToBin(audio, [b]);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(audio.controller.track, c);
    });

    test('deleting for good also forgets the song', () async {
      await audio.store.savePosition(b.reference, const Duration(seconds: 42));
      await audio.store.setOverride(
        b.reference,
        const AudioTags(title: 'My title'),
      );
      final id = await audio.store.createPlaylist('Mix');
      await audio.store.addToPlaylist(id, [b.libraryFile, c.libraryFile]);

      final outcome = await deleteTracksForGood(audio, [b]);
      expect(outcome.done, 1);
      expect(await File.fromUri(b.reference).exists(), isFalse);
      expect(audio.bin.items, isEmpty, reason: 'it did not go to the bin');
      expect(audio.store.position(b.reference), isNull);
      expect(audio.store.trackOverride(b.reference), isNull);
      expect(audio.store.playlists.single.entries.map((e) => e.reference), [
        c.reference,
      ]);
      expect(library.tracks, hasLength(2));
    });

    test('a failure is reported and the rest still go', () async {
      // A folder PORTA may not write to: the bin cannot be made beside it.
      final locked = await makeSong('Locked.mp3', folder: 'Locked');
      final parent = Directory(locked.folder!);
      await Process.run('chmod', ['555', parent.path]);
      addTearDown(() => Process.run('chmod', ['755', parent.path]));

      final outcome = await moveTracksToBin(audio, [locked, b]);
      expect(outcome.done, 1);
      expect(outcome.problem, isNotNull);
      expect(await File.fromUri(locked.reference).exists(), isTrue);
      expect(audio.bin.items.single.original, b.reference);
    }, skip: Platform.isWindows ? 'needs POSIX permissions' : false);

    test('a listed song whose file is already gone is tidied away', () async {
      await File.fromUri(a.reference).delete();
      await audio.store.savePosition(a.reference, const Duration(seconds: 5));
      final outcome = await moveTracksToBin(audio, [a]);
      expect(outcome.done, 0);
      expect(outcome.gone, 1);
      expect(outcome.problem, isNull);
      expect(
        library.tracks.map((t) => t.reference),
        isNot(contains(a.reference)),
      );
      expect(audio.bin.items, isEmpty, reason: 'there is nothing to restore');
      expect(audio.store.position(a.reference), isNull);
    });

    test('renaming moves what PORTA knows to the new name', () async {
      await audio.store.savePosition(b.reference, const Duration(seconds: 42));
      await audio.store.setOverride(
        b.reference,
        const AudioTags(title: 'My title'),
      );
      await audio.store.setLyricsTiming(
        b.reference,
        const LyricsTiming(Duration(milliseconds: 500), 1.01),
      );
      final id = await audio.store.createPlaylist('Mix');
      await audio.store.addToPlaylist(id, [b.libraryFile]);
      await audio.controller.playTracks([a, b, c], start: 0);

      final moved = await renameSong(b, 'Brave', audio);
      expect(moved.pathSegments.last, 'Brave.mp3');
      expect(await File.fromUri(b.reference).exists(), isFalse);
      expect(await File.fromUri(moved).exists(), isTrue);

      expect(audio.store.position(b.reference), isNull);
      expect(audio.store.position(moved), const Duration(seconds: 42));
      expect(audio.store.trackOverride(moved)?.title, 'My title');
      expect(audio.store.lyricsTiming(moved).isNone, isFalse);
      expect(audio.store.lyricsTiming(b.reference).isNone, isTrue);
      final entry = audio.store.playlists.single.entries.single;
      expect(entry.reference, moved);
      expect(entry.details.name, 'Brave.mp3');
      expect(library.track(moved), isNotNull);
      expect(library.track(b.reference), isNull);
      expect(audio.controller.queue.entries.map((e) => e.track.reference), [
        a.reference,
        moved,
        c.reference,
      ], reason: 'the queue keeps its order under the new name');
    });

    test('the file index hears about every change PORTA makes', () async {
      final calls = <String>[];
      const channelName = 'porta/test_index_sync';
      const channel = MethodChannel(channelName);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'deviceIndexForget') {
              calls.add(
                'forget ${((call.arguments as Map)['paths'] as List).join(',')}',
              );
            } else if (call.method == 'deviceIndexStart') {
              calls.add('scan');
            }
            return {'access': 'granted', 'counts': <String, int>{}};
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );
      final device = DeviceLibrary(android: true, channel: channel);
      addTearDown(device.dispose);
      final store = AudioStore();
      final withIndex = AudioLibrary(
        store: store,
        library: LocalLibrary(),
        device: device,
        source: AudioLibrarySource.musicFolders,
        readTags: (path, {artwork = false}) async => ParsedAudio.empty,
        folderExists: (folder) async => true,
        listFolder: (folder) => onDisk([a, b, c]),
      );
      final services = AudioServices(store: store, controller: audio.controller)
        ..useLibrary(withIndex);
      await withIndex.reload();

      await moveTracksToBin(services, [a]);
      expect(calls, ['forget ${a.reference.toFilePath()}']);

      calls.clear();
      final moved = await renameSong(b, 'Brave', services);
      expect(calls.first, 'forget ${b.reference.toFilePath()}');
      expect(calls, contains('scan'), reason: 'the new name is found');
      expect(moved.pathSegments.last, 'Brave.mp3');

      calls.clear();
      await services.bin.restore(services.bin.items.single);
      expect(calls, contains('scan'));

      calls.clear();
      await deleteTracksForGood(services, [c]);
      expect(calls, ['forget ${c.reference.toFilePath()}']);
    });

    test(
      'names with a percent sign, a hash or a space survive rename and restore',
      () async {
        final odd = await makeSong('100% Pure #1.mp3');
        final store = audio.store;
        final id = await store.createPlaylist('Odd');
        await store.addToPlaylist(id, [odd.libraryFile]);

        final moved = await renameSong(odd, '50% Pure #2', audio);
        expect(moved.pathSegments.last, '50% Pure #2.mp3');
        expect(await File.fromUri(moved).exists(), isTrue);
        final entry = store.playlists
            .firstWhere((p) => p.id == id)
            .entries
            .single;
        expect(entry.reference, moved);
        expect(entry.details.name, '50% Pure #2.mp3');

        final renamedTrack = AudioTrack(
          reference: moved,
          details: FileDetails(name: '50% Pure #2.mp3', byteLength: 2048),
          folder: odd.folder,
          tags: odd.tags,
        );
        await moveTracksToBin(audio, [renamedTrack]);
        await File('${File.fromUri(moved).parent.path}/50% Pure #2.mp3')
            .writeAsBytes([1]);
        // The old name is taken, so the song comes back under a new name.
        final back = await audio.bin.restore(audio.bin.items.single);
        expect(back.pathSegments.last, '50% Pure #2 (restored).mp3');
        expect(await File.fromUri(back).exists(), isTrue);
        final restoredEntry = store.playlists
            .firstWhere((p) => p.id == id)
            .entries
            .single;
        expect(restoredEntry.reference, back);
        expect(restoredEntry.details.name, '50% Pure #2 (restored).mp3');
      },
    );

    test('songs binned by an older version move to the shared bin', () async {
      final file = File('${root.path}/audio.json');
      final stored = File('${root.path}/Music/.porta-bin/.1-Old.mp3');
      await stored.create(recursive: true);
      await file.writeAsString(
        jsonEncode({
          'bin': [
            {
              'from': Uri.file('${root.path}/Music/Old.mp3').toString(),
              'to': stored.uri.toString(),
              'name': 'Old.mp3',
              'at': 1,
              'title': 'Old song',
            },
          ],
        }),
      );
      AudioStore open() =>
          AudioStore(data: JsonFile(() async => file, maxBytes: 1 << 20));
      final store = open();
      await store.load();

      // A bin that cannot save must leave the songs where they are recorded.
      final broken = Bin(
        data: JsonFile(
          () async => throw const FileSystemException(),
          maxBytes: 1 << 20,
        ),
      );
      await AudioServices.adoptOlderBin(store, broken);
      expect(store.olderBin, hasLength(1));

      final bin = Bin();
      await AudioServices.adoptOlderBin(store, bin);
      expect(bin.items.single.title, 'Old song');
      expect(bin.items.single.stored, stored.uri);
      final again = open();
      await again.load();
      expect(again.olderBin, isEmpty, reason: 'handed over once');
    });

    test('data moved by a rename survives a restart', () async {
      AudioStore open() => AudioStore(
        data: JsonFile(
          () async => File('${root.path}/audio.json'),
          maxBytes: 1 << 20,
        ),
      );
      final store = open();
      await store.load();
      await store.savePosition(b.reference, const Duration(seconds: 9));
      final moved = Uri.file('${root.path}/Music/Brave.mp3');
      await store.moveTrack(b.reference, moved, 'Brave.mp3');
      await store.flush();
      final reopened = open();
      await reopened.load();
      expect(reopened.position(moved), const Duration(seconds: 9));
      expect(reopened.position(b.reference), isNull);
    });
  });
}
