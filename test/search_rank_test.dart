import 'package:flutter_test/flutter_test.dart';
import 'package:porta/features/audio/domain/audio_track.dart';
import 'package:porta/features/audio/domain/search_rank.dart';
import 'package:porta/features/files/file_details.dart';

AudioTrack song(
  String file, {
  String? title,
  String? artist,
  String? album,
  String? genre,
  String? composer,
  String? albumArtist,
  String folder = '/music/Misc',
}) => AudioTrack(
  reference: Uri.file('$folder/$file'),
  details: FileDetails(name: file),
  folder: folder,
  tags: AudioTags(
    title: title,
    artist: artist,
    album: album,
    genre: genre,
    composer: composer,
    albumArtist: albumArtist,
  ),
);

void main() {
  test('words are split on any whitespace and lower-cased', () {
    expect(searchTerms('  Morning   LIGHT\t'), ['morning', 'light']);
    expect(searchTerms('   '), isEmpty);
  });

  group('scoring', () {
    test('a title that starts with the word beats one that contains it', () {
      final starts = song('a.mp3', title: 'Sunrise Song');
      final contains = song('b.mp3', title: 'Before Sunrise');
      final artist = song('c.mp3', title: 'Quiet', artist: 'Sunrise Band');
      final folder = song('d.mp3', title: 'Calm', folder: '/music/Sunrise');
      final terms = searchTerms('sunrise');
      expect(searchScore(starts, terms), 0);
      expect(searchScore(contains, terms), 1);
      expect(searchScore(artist, terms), 2);
      expect(searchScore(folder, terms), 3);
    });

    test(
      'every word must fit, and across title and artist counts as shown',
      () {
        final track = song('a.mp3', title: 'Light', artist: 'Mira');
        expect(searchScore(track, searchTerms('mira light')), 2);
        expect(searchScore(track, searchTerms('light zzz')), 3);
      },
    );
  });

  test('ranking puts the best first and keeps the original order for ties', () {
    final tracks = [
      song('z.mp3', title: 'Calm', folder: '/music/Sunrise'),
      song('y.mp3', title: 'Before Sunrise'),
      song('x.mp3', title: 'Sunrise One'),
      song('w.mp3', title: 'Sunrise Two'),
      song('v.mp3', title: 'Quiet', artist: 'Sunrise Band'),
    ];
    final ranked = rankSearchResults(tracks, 'sunrise');
    expect(ranked.map((t) => t.title), [
      'Sunrise One',
      'Sunrise Two',
      'Before Sunrise',
      'Quiet',
      'Calm',
    ]);
  });

  group('the note that explains a match', () {
    final terms = searchTerms('sunrise');

    test('is absent when the row already shows the match', () {
      expect(searchMatchNote(song('a.mp3', title: 'Sunrise'), terms), isNull);
      expect(
        searchMatchNote(
          song('a.mp3', title: 'Quiet', artist: 'Sunrise'),
          terms,
        ),
        isNull,
      );
    });

    test('names the field that matched, most telling first', () {
      expect(
        searchMatchNote(song('sunrise-01.mp3', title: 'Quiet'), terms),
        'File name: sunrise-01.mp3',
      );
      expect(
        searchMatchNote(
          song('a.mp3', title: 'Quiet', composer: 'Sunrise Choir'),
          terms,
        ),
        'Composer: Sunrise Choir',
      );
      expect(
        searchMatchNote(song('a.mp3', title: 'Quiet', genre: 'Sunrise'), terms),
        'Genre: Sunrise',
      );
      expect(
        searchMatchNote(
          song('a.mp3', title: 'Quiet', folder: '/music/Sunrise Collection'),
          terms,
        ),
        'In folder Sunrise Collection',
      );
    });
  });
}
