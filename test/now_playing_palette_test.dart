import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:porta/features/audio/domain/audio_track.dart';
import 'package:porta/features/audio/presentation/now_playing_palette.dart';
import 'package:porta/features/files/file_details.dart';

AudioTrack track(String name, {bool hasArtwork = false}) => AudioTrack(
  reference: Uri.file('/music/$name'),
  details: FileDetails(name: name),
  tags: AudioTags(hasArtwork: hasArtwork),
);

double contrast(Color a, Color b) {
  final first = a.computeLuminance();
  final second = b.computeLuminance();
  final lighter = first > second ? first : second;
  final darker = first > second ? second : first;
  return (lighter + 0.05) / (darker + 0.05);
}

void main() {
  test('a track with its own cover keeps the artwork colours', () {
    expect(NowPlayingPalette.forTrack(null), isNull);
    expect(
      NowPlayingPalette.forTrack(track('cover.mp3', hasArtwork: true)),
      isNull,
    );
  });

  test('the same track keeps one theme, so nothing moves on rebuild', () {
    final first = NowPlayingPalette.forTrack(track('song.mp3'));
    final again = NowPlayingPalette.forTrack(track('song.mp3'));
    expect(first, isNotNull);
    expect(identical(first, again), isTrue);
    expect(first!.name, again!.name);
  });

  test('a different track can land on a different theme', () {
    final names = {
      for (var i = 0; i < 40; i++)
        NowPlayingPalette.forTrack(track('song$i.mp3'))!.name,
    };
    expect(names.length, greaterThan(3));
    expect(names.length, lessThanOrEqualTo(NowPlayingPalette.curated.length));
  });

  test('accent and chip text stay readable on every palette', () {
    for (final palette in NowPlayingPalette.curated) {
      for (final brightness in Brightness.values) {
        final colors = palette.colorsFor(brightness);
        expect(
          contrast(colors.accent, colors.onAccent),
          greaterThan(4.5),
          reason: '${palette.name} ${brightness.name} play button',
        );
        expect(
          contrast(colors.container, colors.onContainer),
          greaterThan(4.5),
          reason: '${palette.name} ${brightness.name} favourite chip',
        );
      }
    }
  });

  test('body text keeps its contrast against the wash', () {
    // Dark washes sit behind light text, light washes behind dark text. The
    // wash may change hue, never how readable the title is.
    const darkText = Color(0xFFFBF5EB);
    const lightText = Color(0xFF241A13);
    for (final palette in NowPlayingPalette.curated) {
      final dark = palette.colorsFor(Brightness.dark);
      final light = palette.colorsFor(Brightness.light);
      expect(
        contrast(dark.deep, darkText),
        greaterThan(12),
        reason: '${palette.name} dark',
      );
      expect(
        contrast(light.deep, lightText),
        greaterThan(10),
        reason: '${palette.name} light',
      );
    }
  });
}
