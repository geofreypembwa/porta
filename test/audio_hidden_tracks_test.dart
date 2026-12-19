import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:porta/features/audio/data/audio_library.dart';
import 'package:porta/features/audio/data/audio_store.dart';
import 'package:porta/features/audio/data/json_file.dart';
import 'package:porta/features/audio/domain/audio_track.dart';
import 'package:porta/features/audio/domain/tag_reader.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/library/local_library.dart';

AudioTrack track(String name) => AudioTrack(
  reference: Uri.file('/music/$name'),
  details: FileDetails(name: name),
  folder: '/music',
);

AudioLibrary libraryOf(AudioStore store, List<AudioTrack> tracks) =>
    AudioLibrary(
      store: store,
      library: LocalLibrary(),
      source: AudioLibrarySource.musicFolders,
      readTags: (path, {artwork = false}) async => ParsedAudio.empty,
      folderExists: (folder) async => true,
      listFolder: (folder) => Stream.fromIterable(tracks),
    );

void main() {
  group('hidden tracks', () {
    test(
      'a hidden track leaves the library and comes back when unhidden',
      () async {
        final store = AudioStore();
        await store.addMusicFolder('/music');
        final library = libraryOf(store, [track('a.mp3'), track('b.mp3')]);
        await library.reload();
        expect(library.tracks.map((t) => t.filename), ['a.mp3', 'b.mp3']);

        await store.hideTrack(track('a.mp3').libraryFile);
        await library.reload();
        expect(library.tracks.map((t) => t.filename), ['b.mp3']);
        expect(store.isHidden(track('a.mp3').reference), isTrue);
        expect(store.hiddenTracks.single.name, 'a.mp3');

        await store.unhideTrack(track('a.mp3').reference);
        await library.reload();
        expect(library.tracks.map((t) => t.filename), ['a.mp3', 'b.mp3']);
        expect(store.hiddenTracks, isEmpty);
      },
    );

    test('hiding the same track twice keeps one entry', () async {
      final store = AudioStore();
      final file = track('a.mp3').libraryFile;
      await store.hideTrack(file);
      await store.hideTrack(file);

      expect(store.hiddenTracks, hasLength(1));
    });

    test('unhide all empties the list', () async {
      final store = AudioStore();
      await store.hideTrack(track('a.mp3').libraryFile);
      await store.hideTrack(track('b.mp3').libraryFile);
      await store.unhideAll();

      expect(store.hiddenTracks, isEmpty);
    });

    test('the list is bounded', () async {
      final store = AudioStore();
      for (var i = 0; i < AudioStore.maxHiddenTracks; i++) {
        await store.hideTrack(track('t$i.mp3').libraryFile);
      }

      await expectLater(
        store.hideTrack(track('one-too-many.mp3').libraryFile),
        throwsA(isA<AudioStoreLimit>()),
      );
      expect(store.hiddenTracks, hasLength(AudioStore.maxHiddenTracks));
    });

    test('survives a restart', () async {
      final directory = await Directory.systemTemp.createTemp('porta-hidden-');
      addTearDown(() => directory.delete(recursive: true));
      AudioStore open() => AudioStore(
        data: JsonFile(
          () async => File('${directory.path}/audio.json'),
          maxBytes: 1 << 20,
        ),
        catalog: JsonFile(
          () async => File('${directory.path}/catalog.json'),
          maxBytes: 1 << 20,
        ),
      );
      final store = open();
      await store.load();
      await store.hideTrack(track('a.mp3').libraryFile);
      await store.flush();

      final reopened = open();
      await reopened.load();
      expect(reopened.isHidden(track('a.mp3').reference), isTrue);
      expect(reopened.hiddenTracks.single.name, 'a.mp3');
    });
  });
}
