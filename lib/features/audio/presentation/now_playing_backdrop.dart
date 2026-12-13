import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../../app/porta_theme.dart';
import '../audio_services.dart';
import '../domain/audio_track.dart';
import 'now_playing_palette.dart';

/// The backdrop behind Now Playing: the track's own cover, out of focus and
/// stretched behind the whole screen, warmed with the accent and then darkened
/// from the top and the bottom so text keeps its contrast.
///
/// PORTA never fetches artwork, so this is derived from the embedded cover
/// alone. The cover is decoded tiny before it is blurred, which keeps the work
/// a few hundred pixels instead of a full resolution image.
///
/// A track without a cover has nothing to derive colour from, so it is given a
/// [palette] instead: the same wash, drawn from curated colours rather than a
/// photograph.
class NowPlayingBackdrop extends StatefulWidget {
  const NowPlayingBackdrop({super.key, required this.track, this.palette});

  final AudioTrack? track;
  final NowPlayingPalette? palette;

  @override
  State<NowPlayingBackdrop> createState() => _NowPlayingBackdropState();
}

class _NowPlayingBackdropState extends State<NowPlayingBackdrop> {
  Future<Uint8List?>? _cover;
  Uri? _reference;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _load();
  }

  @override
  void didUpdateWidget(NowPlayingBackdrop oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.track?.reference != widget.track?.reference ||
        oldWidget.track?.tags.hasArtwork != widget.track?.tags.hasArtwork ||
        (oldWidget.palette == null) != (widget.palette == null)) {
      _cover = null;
      _load();
    }
  }

  void _load() {
    final track = widget.track;
    if (widget.palette != null) {
      _reference = track?.reference;
      _cover = null;
      return;
    }
    final audio = AudioScope.maybeOf(context);
    if (track?.reference == _reference && _cover != null) return;
    _reference = track?.reference;
    _cover = track == null || audio == null ? null : audio.artworkFor(track);
  }

  @override
  Widget build(BuildContext context) {
    final palette = PortaPalette.of(context);
    final brightness = Theme.of(context).brightness;
    final dark = brightness == Brightness.dark;
    final cover = _cover;
    final themeColors = widget.palette?.colorsFor(brightness);
    // The veil is deliberately lighter where the artwork is on its own and
    // heavier from the metadata down, because the cover can be bright enough
    // to drop secondary text below 4.5:1. At these alphas the title still
    // clears 7:1 and the artist, album and time labels clear 4.5:1 over a
    // near-white cover.
    final veil = dark
        ? const [1.0, .96, .80, .55, .42, .38, .55, .66, .70, .74, .78, .82]
        : const [1.0, .95, .72, .46, .34, .30, .46, .62, .68, .74, .80, .84];

    return RepaintBoundary(
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 300),
        switchInCurve: Curves.easeInOut,
        switchOutCurve: Curves.easeInOut,
        child: Stack(
          key: ValueKey(widget.track?.reference),
          fit: StackFit.expand,
          children: [
            ColoredBox(color: themeColors?.deep ?? palette.background),
            if (cover != null && themeColors == null)
              FutureBuilder<Uint8List?>(
                key: ValueKey(widget.track?.reference),
                future: cover,
                builder: (context, snapshot) {
                  final bytes = snapshot.data;
                  if (bytes == null) return const SizedBox.shrink();
                  return ClipRect(
                    child: ImageFiltered(
                      imageFilter: ui.ImageFilter.blur(
                        sigmaX: 34,
                        sigmaY: 34,
                        tileMode: ui.TileMode.decal,
                      ),
                      child: Transform.scale(
                        scale: 1.4,
                        child: Image.memory(
                          bytes,
                          fit: BoxFit.cover,
                          cacheWidth: 48,
                          gaplessPlayback: true,
                          excludeFromSemantics: true,
                        ),
                      ),
                    ),
                  );
                },
              ),
            // Nothing to colour the screen from, so the wash comes from the
            // track's palette: one deep tint that falls away towards the bottom,
            // leaving the screen's own surface behind the controls.
            if (themeColors != null)
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      themeColors.wash,
                      themeColors.wash,
                      themeColors.deep,
                    ],
                    stops: const [0, .58, 1],
                  ),
                ),
              ),
            // Bloom behind the artwork, from the cover or from the palette.
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: const Alignment(0, -0.1),
                  radius: 1.15,
                  colors: [
                    (themeColors?.glow ?? palette.accent).withValues(
                      alpha: themeColors == null
                          ? (dark ? .16 : .10)
                          : (dark ? .30 : .18),
                    ),
                    (themeColors?.glow ?? palette.accent).withValues(
                      alpha: themeColors == null
                          ? (dark ? .06 : .04)
                          : (dark ? .12 : .07),
                    ),
                    (themeColors?.glow ?? palette.accent).withValues(alpha: 0),
                  ],
                  stops: const [0, .45, 1],
                ),
              ),
            ),
            // A photograph has to be tamed before text can sit on it. A curated
            // wash is already safe, and a veil over it would only dull it.
            if (themeColors == null)
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      for (final alpha in veil)
                        palette.background.withValues(alpha: alpha),
                    ],
                    stops: const [
                      0,
                      .07,
                      .14,
                      .22,
                      .31,
                      .41,
                      .5,
                      .58,
                      .67,
                      .78,
                      .88,
                      1,
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
