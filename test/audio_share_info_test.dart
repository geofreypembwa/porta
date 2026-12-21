import 'package:flutter_test/flutter_test.dart';
import 'package:porta/features/audio/domain/audio_track.dart';
import 'package:porta/features/audio/presentation/track_file_actions.dart';
import 'package:porta/features/files/file_details.dart';

void main() {
  AudioTrack track({
    AudioTags tags = AudioTags.empty,
    Duration? duration,
    String name = 'antenna.mp3',
  }) => AudioTrack(
    reference: Uri.file('/storage/emulated/0/Private Folder/$name'),
    details: FileDetails(name: name, byteLength: 10),
    tags: tags,
    duration: duration,
  );

  test('track info lists title, artist, album, year, genre and length', () {
    final text = trackInfoText(
      track(
        tags: const AudioTags(
          title: 'Antenna',
          artist: 'Zuchu',
          album: 'Peace and Money',
          year: 2021,
          genre: 'Afrobeats',
        ),
        duration: const Duration(minutes: 4, seconds: 5),
      ),
    );
    expect(
      text,
      'Antenna\nZuchu · Peace and Money\n2021 · Afrobeats\n4:05 · MP3',
    );
  });

  test('missing facts leave their line out, and no path is shared', () {
    final text = trackInfoText(track());
    expect(text, 'antenna\nMP3');
    expect(text, isNot(contains('Private Folder')));
    expect(text, isNot(contains('/storage')));
    expect(
      trackInfoText(track(), duration: const Duration(seconds: 61)),
      'antenna\n1:01 · MP3',
      reason: 'a length the player knows is used when the library has none',
    );
  });
}
