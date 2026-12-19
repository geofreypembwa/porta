import 'package:flutter_test/flutter_test.dart';
import 'package:porta/features/audio/domain/audio_track.dart';
import 'package:porta/features/audio/domain/duplicates.dart';
import 'package:porta/features/files/file_details.dart';

AudioTrack track(String path, {String? title, String? artist, int? seconds}) =>
    AudioTrack(
      reference: Uri.file(path),
      details: FileDetails(name: path.split('/').last),
      duration: seconds == null ? null : Duration(seconds: seconds),
      tags: AudioTags(title: title, artist: artist),
    );

void main() {
  group('findDuplicateGroups', () {
    test('groups the same title and artist despite case and punctuation', () {
      final groups = findDuplicateGroups([
        track('/a/hello.mp3', title: 'Hello!', artist: 'Adele', seconds: 295),
        track('/b/Hello.mp3', title: 'hello', artist: 'ADELE', seconds: 296),
        track('/a/other.mp3', title: 'Skyfall', artist: 'Adele', seconds: 286),
      ]);

      expect(groups, hasLength(1));
      expect(groups.single.tracks.map((t) => t.reference.path), [
        '/a/hello.mp3',
        '/b/Hello.mp3',
      ]);
      expect(groups.single.title, 'Hello!');
      expect(groups.single.artist, 'Adele');
    });

    test('keeps different recordings apart when the durations differ', () {
      final groups = findDuplicateGroups([
        track('/studio.mp3', title: 'Song', artist: 'Band', seconds: 200),
        track('/live.mp3', title: 'Song', artist: 'Band', seconds: 340),
      ]);

      expect(groups, isEmpty);
    });

    test(
      'does not treat a lone track, or the same file twice, as a duplicate',
      () {
        final once = track(
          '/a.mp3',
          title: 'Song',
          artist: 'Band',
          seconds: 200,
        );

        expect(findDuplicateGroups([once]), isEmpty);
        expect(findDuplicateGroups([once, once]), isEmpty);
      },
    );

    test('needs known durations to match untagged artists', () {
      final unknown = [track('/a/Intro.mp3'), track('/b/Intro.mp3')];
      expect(findDuplicateGroups(unknown), isEmpty);

      final known = [
        track('/a/Intro.mp3', seconds: 30),
        track('/b/Intro.mp3', seconds: 31),
      ];
      expect(findDuplicateGroups(known), hasLength(1));
    });

    test('lets a tagged artist match a copy whose duration is unknown', () {
      final groups = findDuplicateGroups([
        track('/a.mp3', title: 'Song', artist: 'Band', seconds: 200),
        track('/b.mp3', title: 'Song', artist: 'Band'),
      ]);

      expect(groups, hasLength(1));
      expect(groups.single.tracks, hasLength(2));
    });

    test('ignores titles with no letters or digits', () {
      final groups = findDuplicateGroups([
        track('/a.mp3', title: '???', artist: 'Band', seconds: 100),
        track('/b.mp3', title: '...', artist: 'Band', seconds: 100),
      ]);

      expect(groups, isEmpty);
    });

    test('lists the biggest groups first, then by title', () {
      final groups = findDuplicateGroups([
        track('/z1.mp3', title: 'Zed', artist: 'A', seconds: 100),
        track('/z2.mp3', title: 'Zed', artist: 'A', seconds: 100),
        track('/b1.mp3', title: 'Bee', artist: 'A', seconds: 100),
        track('/b2.mp3', title: 'Bee', artist: 'A', seconds: 100),
        track('/b3.mp3', title: 'Bee', artist: 'A', seconds: 100),
        track('/a1.mp3', title: 'Ant', artist: 'A', seconds: 100),
        track('/a2.mp3', title: 'Ant', artist: 'A', seconds: 100),
      ]);

      expect(groups.map((g) => g.title), ['Bee', 'Ant', 'Zed']);
    });

    test('bounds the number of groups', () {
      final tracks = [
        for (var i = 0; i < 250; i++) ...[
          track('/a$i.mp3', title: 'Song $i', artist: 'Band', seconds: 100),
          track('/b$i.mp3', title: 'Song $i', artist: 'Band', seconds: 100),
        ],
      ];

      expect(findDuplicateGroups(tracks), hasLength(maxDuplicateGroups));
    });
  });
}
