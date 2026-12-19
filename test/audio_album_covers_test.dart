import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:porta/features/audio/data/album_covers.dart';
import 'package:porta/features/audio/data/audio_store.dart';
import 'package:porta/features/audio/data/json_file.dart';

Uint8List bytes(int length, [int fill = 7]) =>
    Uint8List.fromList(List.filled(length, fill));

void main() {
  group('album covers', () {
    test('a chosen cover is stored and read back', () async {
      final store = AudioStore(coverFiles: MemoryCoverFiles());
      await store.setAlbumCover('dawn', bytes(100));

      expect(store.hasAlbumCover('dawn'), isTrue);
      expect(store.hasAlbumCover('other'), isFalse);
      expect(await store.albumCover('dawn'), bytes(100));
      expect(await store.albumCover('other'), isNull);
    });

    test('replacing a cover removes the old file', () async {
      final files = MemoryCoverFiles();
      final store = AudioStore(coverFiles: files);
      await store.setAlbumCover('dawn', bytes(10, 1));
      await store.setAlbumCover('dawn', bytes(10, 2));

      expect(await store.albumCover('dawn'), bytes(10, 2));
      expect(files.names, hasLength(1));
    });

    test(
      'clearing returns to the embedded cover and deletes the file',
      () async {
        final files = MemoryCoverFiles();
        final store = AudioStore(coverFiles: files);
        await store.setAlbumCover('dawn', bytes(10));
        await store.clearAlbumCover('dawn');

        expect(store.hasAlbumCover('dawn'), isFalse);
        expect(files.names, isEmpty);
      },
    );

    test('rejects an image that is too large', () async {
      final store = AudioStore(coverFiles: MemoryCoverFiles());

      await expectLater(
        store.setAlbumCover('dawn', bytes(AudioStore.maxCoverBytes + 1)),
        throwsA(isA<AudioStoreLimit>()),
      );
      expect(store.hasAlbumCover('dawn'), isFalse);
    });

    test('the number of chosen covers is bounded', () async {
      final files = MemoryCoverFiles();
      final store = AudioStore(coverFiles: files);
      for (var i = 0; i < AudioStore.maxAlbumCovers; i++) {
        await store.setAlbumCover('album $i', bytes(4));
      }

      await expectLater(
        store.setAlbumCover('one too many', bytes(4)),
        throwsA(isA<AudioStoreLimit>()),
      );
      // Replacing an existing album is still allowed at the limit.
      await store.setAlbumCover('album 0', bytes(5));
      expect(files.names, hasLength(AudioStore.maxAlbumCovers));
    });

    test('a failed save leaves no cover and no orphan file', () async {
      final files = MemoryCoverFiles();
      final store = AudioStore(
        data: JsonFile(
          () async => throw const FileSystemException('full'),
          maxBytes: 1 << 20,
        ),
        coverFiles: files,
      );

      await expectLater(
        store.setAlbumCover('dawn', bytes(4)),
        throwsA(isA<AudioStoreFailure>()),
      );
      expect(store.hasAlbumCover('dawn'), isFalse);
      expect(files.names, isEmpty);
    });

    test('survives a restart', () async {
      final directory = await Directory.systemTemp.createTemp('porta-cover-');
      addTearDown(() => directory.delete(recursive: true));
      AudioStore open() => AudioStore(
        data: JsonFile(
          () async => File('${directory.path}/audio.json'),
          maxBytes: 1 << 20,
        ),
        coverFiles: DirectoryCoverFiles(() async => directory),
      );
      final store = open();
      await store.load();
      await store.setAlbumCover('dawn', bytes(64, 9));
      await store.flush();

      final reopened = open();
      await reopened.load();
      expect(reopened.hasAlbumCover('dawn'), isTrue);
      expect(await reopened.albumCover('dawn'), bytes(64, 9));
    });
  });
}
