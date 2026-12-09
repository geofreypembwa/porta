import 'package:material_ui/material_ui.dart';

import '../domain/audio_track.dart';

/// The colours of one Now Playing theme, already resolved for one brightness.
///
/// Every value is chosen so the screen keeps PORTA's structure: the wash stays
/// deep in dark mode and light in light mode, so text contrast does not move
/// when the theme changes — only the hue does.
@immutable
class NowPlayingColors {
  const NowPlayingColors({
    required this.wash,
    required this.deep,
    required this.glow,
    required this.accent,
    required this.onAccent,
    required this.container,
    required this.onContainer,
  });

  /// The tint the screen settles into, and the middle of the wash.
  final Color wash;

  /// The darker end of the wash, used at the bottom and behind the veil.
  final Color deep;

  /// The bloom placed behind the artwork.
  final Color glow;

  /// Play/Pause, the seek bar, and other active states.
  final Color accent;

  /// Text and icons drawn on [accent].
  final Color onAccent;

  /// The favourite chip and the artwork placeholder.
  final Color container;

  /// The star on [container].
  final Color onContainer;
}

/// A named theme used when a track has no cover of its own to colour the
/// screen with. Palettes are kept inside PORTA's language: charcoal and warm
/// brown in dark mode, parchment in light mode, with one saturated accent.
@immutable
class NowPlayingPalette {
  const NowPlayingPalette({
    required this.name,
    required this.dark,
    required this.light,
  });

  final String name;
  final NowPlayingColors dark;
  final NowPlayingColors light;

  NowPlayingColors colorsFor(Brightness brightness) =>
      brightness == Brightness.dark ? dark : light;

  /// The curated set. Each entry pairs a deep wash with one accent of the same
  /// temperature, so nothing reads as a random colour picked out of the air.
  static const List<NowPlayingPalette> curated = [
    NowPlayingPalette(
      name: 'Ember',
      dark: NowPlayingColors(
        wash: Color(0xFF241812),
        deep: Color(0xFF120E0B),
        glow: Color(0xFFFFAC63),
        accent: Color(0xFFFFAC63),
        onAccent: Color(0xFF2A1400),
        container: Color(0xFF3A2415),
        onContainer: Color(0xFFFFD9B0),
      ),
      light: NowPlayingColors(
        wash: Color(0xFFF3E3D0),
        deep: Color(0xFFF9F3E9),
        glow: Color(0xFFC4661F),
        accent: Color(0xFF8D3916),
        onAccent: Color(0xFFFFFFFF),
        container: Color(0xFFEBD5BC),
        onContainer: Color(0xFF4A2408),
      ),
    ),
    NowPlayingPalette(
      name: 'Tide',
      dark: NowPlayingColors(
        wash: Color(0xFF10201F),
        deep: Color(0xFF0A1312),
        glow: Color(0xFF5FC8B6),
        accent: Color(0xFF6FD6C3),
        onAccent: Color(0xFF052420),
        container: Color(0xFF1A3330),
        onContainer: Color(0xFFC7F4EA),
      ),
      light: NowPlayingColors(
        wash: Color(0xFFDDEDE9),
        deep: Color(0xFFF6FBF9),
        glow: Color(0xFF2C8578),
        accent: Color(0xFF1B6B5F),
        onAccent: Color(0xFFFFFFFF),
        container: Color(0xFFCBE5DF),
        onContainer: Color(0xFF0B3A32),
      ),
    ),
    NowPlayingPalette(
      name: 'Iris',
      dark: NowPlayingColors(
        wash: Color(0xFF1B1730),
        deep: Color(0xFF0E0C1A),
        glow: Color(0xFFA08DFF),
        accent: Color(0xFFAE9CFF),
        onAccent: Color(0xFF150C33),
        container: Color(0xFF2A2450),
        onContainer: Color(0xFFDED7FF),
      ),
      light: NowPlayingColors(
        wash: Color(0xFFE6E1F7),
        deep: Color(0xFFF8F6FD),
        glow: Color(0xFF5B45B8),
        accent: Color(0xFF4A34A0),
        onAccent: Color(0xFFFFFFFF),
        container: Color(0xFFD8D0F2),
        onContainer: Color(0xFF241A52),
      ),
    ),
    NowPlayingPalette(
      name: 'Rosewood',
      dark: NowPlayingColors(
        wash: Color(0xFF251319),
        deep: Color(0xFF130A0E),
        glow: Color(0xFFE889A2),
        accent: Color(0xFFF296A8),
        onAccent: Color(0xFF2C0711),
        container: Color(0xFF3A1E27),
        onContainer: Color(0xFFFFD3DC),
      ),
      light: NowPlayingColors(
        wash: Color(0xFFF5E0E3),
        deep: Color(0xFFFBF6F6),
        glow: Color(0xFFB04F66),
        accent: Color(0xFF8E3348),
        onAccent: Color(0xFFFFFFFF),
        container: Color(0xFFEFD0D6),
        onContainer: Color(0xFF45121F),
      ),
    ),
    NowPlayingPalette(
      name: 'Moss',
      dark: NowPlayingColors(
        wash: Color(0xFF16200F),
        deep: Color(0xFF0C1208),
        glow: Color(0xFFA6D97F),
        accent: Color(0xFFB0DF8B),
        onAccent: Color(0xFF14240A),
        container: Color(0xFF24331A),
        onContainer: Color(0xFFDCF6C4),
      ),
      light: NowPlayingColors(
        wash: Color(0xFFE7EEDA),
        deep: Color(0xFFF9FBF3),
        glow: Color(0xFF5C7A2A),
        accent: Color(0xFF4C6A1F),
        onAccent: Color(0xFFFFFFFF),
        container: Color(0xFFD9E6C4),
        onContainer: Color(0xFF23310A),
      ),
    ),
    NowPlayingPalette(
      name: 'Slate',
      dark: NowPlayingColors(
        wash: Color(0xFF101B26),
        deep: Color(0xFF090F16),
        glow: Color(0xFF7FC0EA),
        accent: Color(0xFF8ECBF3),
        onAccent: Color(0xFF04202F),
        container: Color(0xFF1A2C3D),
        onContainer: Color(0xFFCFE9FB),
      ),
      light: NowPlayingColors(
        wash: Color(0xFFDFEAF2),
        deep: Color(0xFFF6FAFD),
        glow: Color(0xFF2F6E96),
        accent: Color(0xFF1E5A80),
        onAccent: Color(0xFFFFFFFF),
        container: Color(0xFFCFE2EF),
        onContainer: Color(0xFF0A2C42),
      ),
    ),
  ];

  /// The theme for a track that has no cover, or null when the track brings its
  /// own artwork and the screen should keep its artwork-derived colours.
  ///
  /// The choice is a hash of the track's reference rather than a live random
  /// number: it looks arbitrary across a library, but the same track always
  /// lands on the same theme, so a rebuild, a seek or a pause never changes the
  /// colours. Only showing a different track without artwork picks another.
  static NowPlayingPalette? forTrack(AudioTrack? track) {
    if (track == null || track.tags.hasArtwork) return null;
    return curated[stableIndex(track.reference.toString(), curated.length)];
  }

  /// FNV-1a over the string's code units. Unlike [Object.hashCode] it is
  /// stable between runs and platforms, so a file keeps its theme.
  static int stableIndex(String value, int buckets) {
    var hash = 0x811c9dc5;
    for (var i = 0; i < value.length; i++) {
      hash = (hash ^ value.codeUnitAt(i)) * 0x01000193 & 0xFFFFFFFF;
    }
    // Fold the 32-bit value down so the top bits also reach the index.
    return (hash ^ (hash >> 16)) % buckets;
  }
}
