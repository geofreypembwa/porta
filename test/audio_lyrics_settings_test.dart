import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:porta/features/audio/data/audio_store.dart';
import 'package:porta/features/audio/data/json_file.dart';

void main() {
  group('lyrics display settings', () {
    test('start with everything on and the normal spacing', () {
      final store = AudioStore();
      expect(store.lyricsSweep, isTrue);
      expect(store.lyricsBlur, isTrue);
      expect(store.lyricsFollow, isTrue);
      expect(store.lyricsTapToSeek, isTrue);
      expect(store.lyricsSpacing, 1.0);
      expect(store.tallCover, isFalse);
    });

    test('are kept within their limits', () async {
      final store = AudioStore();
      await store.setLyricsStyle(spacing: 9, scale: 9);
      expect(store.lyricsSpacing, 2.0);
      expect(store.lyricsScale, 2.0);
      await store.setLyricsStyle(spacing: 0, scale: 0);
      expect(store.lyricsSpacing, 0.5);
      expect(store.lyricsScale, 0.8);
    });

    test('survive a restart, with the tall cover choice', () async {
      final directory = await Directory.systemTemp.createTemp('porta-lyrics-');
      addTearDown(() => directory.delete(recursive: true));
      AudioStore open() => AudioStore(
        data: JsonFile(
          () async => File('${directory.path}/audio.json'),
          maxBytes: 1 << 20,
        ),
      );
      final store = open();
      await store.load();
      await store.setLyricsStyle(
        sweep: false,
        blur: false,
        follow: false,
        tapToSeek: false,
        spacing: 1.5,
        centered: true,
      );
      await store.setTallCover(true);
      await store.flush();

      final reopened = open();
      await reopened.load();
      expect(reopened.lyricsSweep, isFalse);
      expect(reopened.lyricsBlur, isFalse);
      expect(reopened.lyricsFollow, isFalse);
      expect(reopened.lyricsTapToSeek, isFalse);
      expect(reopened.lyricsSpacing, 1.5);
      expect(reopened.lyricsCentered, isTrue);
      expect(reopened.tallCover, isTrue);
    });
  });
}
