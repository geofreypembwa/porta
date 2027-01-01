import 'package:flutter_test/flutter_test.dart';
import 'package:porta/features/audio/domain/song_name.dart';

void main() {
  test('a title and artist are read from common file names', () {
    for (final (file, title, artist) in [
      ('The Song.mp3', 'The Song', ''),
      ('Ada - The Song.mp3', 'The Song', 'Ada'),
      ('07 - Ada - The Song.flac', 'The Song', 'Ada'),
      ('1-07 The Song.m4a', 'The Song', ''),
      ('07 The Song.mp3', 'The Song', ''),
      ('3. The Song.mp3', 'The Song', ''),
      ('Ada - Album - 03 - The Song.mp3', 'The Song', 'Ada'),
      ('Ada_-_The_Song.mp3', 'The Song', 'Ada'),
      ('Ada – The Song.ogg', 'The Song', 'Ada'),
      ('99 Luftballons.mp3', '99 Luftballons', ''),
      ('7 Years.mp3', '7 Years', ''),
      ('Jay-Z.mp3', 'Jay-Z', ''),
      ('.mp3', '.mp3', ''),
      (' - .mp3', '-', ''),
    ]) {
      final name = songNameFromFile(file);
      expect((name.title, name.artist), (title, artist), reason: file);
    }
  });
}
