import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../app/porta_theme.dart';
import 'now_playing_pull_up_bar.dart';
import 'vinyl_record.dart';

/// Now Playing for a screen that is wider than it is tall, such as a phone
/// held sideways.
///
/// A song with a cover plays on a record that sits on the left, partly off the
/// screen: the cover is its label and turns while the song plays, a tonearm
/// rests on it, and an arc on its rim shows, and seeks, the position. The
/// right side holds the title, the lyrics when there are some, the seek bar
/// and the transport. Equalizer and Queue open in a pane over the right side
/// instead of rising over the player, so the record keeps turning beside
/// them. A music video keeps a square picture in place of the record.
class NowPlayingLandscape extends StatelessWidget {
  const NowPlayingLandscape({
    super.key,
    required this.details,
    required this.progress,
    required this.transport,
    required this.destination,
    required this.onSelect,
    required this.onCollapse,
    this.label,
    this.artwork,
    this.playing = false,
    this.fraction = 0,
    this.disc = const Color(0xFF6B3A30),
    this.accent = const Color(0xFFFFFFFF),
    this.onSeekFraction,
    this.onTapRecord,
    this.lyrics,
    this.pane,
  }) : assert(
         label != null || artwork != null,
         'Give a record label or a square picture',
       );

  /// The cover for the record's label, built for the label's diameter. When
  /// null the square [artwork] is shown instead.
  final Widget Function(double diameter)? label;

  /// A square picture in place of the record, for a music video.
  final Widget Function(double size)? artwork;

  /// Whether the song is playing: the record turns and the tonearm rests.
  final bool playing;

  /// How far the song has played, 0 to 1, for the arc on the rim.
  final double fraction;

  /// The colour of the record.
  final Color disc;

  /// The colour of the arc's played part.
  final Color accent;

  /// A position chosen on the arc, as a fraction of the song.
  final ValueChanged<double>? onSeekFraction;

  /// The record was tapped.
  final VoidCallback? onTapRecord;

  /// Title, artist, album, favourite star and menu.
  final Widget details;

  /// The seek bar with its times.
  final Widget progress;

  /// The play, skip, shuffle and repeat row.
  final Widget transport;

  /// The synced lyrics, shown between the title and the seek bar when there are
  /// some.
  final Widget? lyrics;

  /// The destination that is open, or null.
  final NowPlayingSheetKind? destination;

  /// Opens a destination, or closes it when it is already the open one.
  final ValueChanged<NowPlayingSheetKind> onSelect;

  /// Leaves the player.
  final VoidCallback onCollapse;

  /// The destination's content, shown in the pane when one is open.
  final Widget? pane;

  static const _destinations = [
    (NowPlayingSheetKind.eq, Icons.tune_rounded, 'Equalizer'),
    (NowPlayingSheetKind.lyrics, Icons.lyrics_outlined, 'Lyrics'),
    (NowPlayingSheetKind.queue, Icons.queue_music_rounded, 'Queue'),
  ];

  Widget _destinationRow(BuildContext context, PortaPalette palette) =>
      LayoutBuilder(
        builder: (context, box) {
          // Icons alone when the column is too narrow for the names.
          final compact = box.maxWidth < 440;
          return Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              for (final (kind, icon, name) in _destinations)
                Tooltip(
                  message: name,
                  child: Semantics(
                    button: true,
                    selected: destination == kind,
                    label: name,
                    child: ExcludeSemantics(
                      child: FilledButton.tonal(
                        key: ValueKey('landscape-$name'),
                        style: FilledButton.styleFrom(
                          minimumSize: Size(compact ? 44 : 0, 40),
                          padding: EdgeInsets.symmetric(
                            horizontal: compact ? 12 : 14,
                          ),
                          backgroundColor: destination == kind
                              ? Theme.of(context).colorScheme.primary
                              : palette.raised,
                          foregroundColor: destination == kind
                              ? Theme.of(context).colorScheme.onPrimary
                              : palette.text,
                        ),
                        onPressed: () => onSelect(kind),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(icon, size: 18),
                            if (!compact) ...[
                              const SizedBox(width: 6),
                              Text(
                                name,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      );

  @override
  Widget build(BuildContext context) {
    final palette = PortaPalette.of(context);
    return LayoutBuilder(
      builder: (context, bounds) {
        final height = bounds.maxHeight;
        final width = bounds.maxWidth;
        const gutter = 16.0;
        const minControls = 300.0;
        final record = label != null;

        // The record: 0.6 of the height in radius puts its centre a little
        // left of the screen's edge-to-edge middle and crops its far side, as
        // a turntable seen close up. It shrinks only when that would leave
        // the controls too little room.
        var radius = height * 0.6;
        double controlsLeft;
        double centreX;
        double centreY;
        if (record) {
          centreX = radius * 0.63;
          final reach = radius * 1.07 + 28;
          if (centreX + reach + gutter + minControls > width) {
            radius = (width - gutter - minControls - 28) / 1.7;
            centreX = radius * 0.63;
          }
          centreY = height * 0.42;
          controlsLeft = centreX + radius * 1.07 + 28;
        } else {
          final square = math
              .min(height - 28, width * (pane == null ? 0.34 : 0.26))
              .clamp(96.0, 380.0);
          centreX = gutter + square / 2;
          centreY = height / 2;
          controlsLeft = gutter + square + 18;
          radius = square / 2;
        }

        final Widget controls;
        if (pane != null) {
          // The pane takes the room of the title and lyrics; the transport stays
          // under it so the song can still be paused or skipped.
          controls = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Material(
                  key: const ValueKey('landscape-pane'),
                  color: palette.raised.withValues(alpha: 0.5),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(24),
                    side: BorderSide(color: palette.border),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: pane,
                ),
              ),
              SizedBox(height: 64, child: transport),
            ],
          );
        } else {
          controls = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  IconButton(
                    tooltip: 'Collapse',
                    onPressed: onCollapse,
                    icon: const Icon(Icons.keyboard_arrow_down_rounded),
                  ),
                  Expanded(child: details),
                ],
              ),
              Expanded(
                child: lyrics == null
                    ? const SizedBox.shrink()
                    // Lines fade out at the top and bottom of their space
                    // instead of being cut off, and line up with the title.
                    : ShaderMask(
                        blendMode: BlendMode.dstIn,
                        shaderCallback: (rect) => const LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Color(0x00000000),
                            Color(0xFF000000),
                            Color(0xFF000000),
                            Color(0x00000000),
                          ],
                          stops: [0.0, 0.14, 0.86, 1.0],
                        ).createShader(rect),
                        child: Padding(
                          padding: const EdgeInsets.only(left: 44),
                          child: lyrics,
                        ),
                      ),
              ),
              SizedBox(height: 56, child: progress),
              SizedBox(height: 68, child: transport),
              _destinationRow(context, palette),
              const SizedBox(height: 4),
            ],
          );
        }

        return ClipRect(
          child: Stack(
            children: [
              if (record)
                Positioned(
                  // The widget is the disc plus its margin on every side, and
                  // its centre is the disc's.
                  left: centreX - radius * (1 + VinylRecord.margin * 2),
                  top: centreY - radius * (1 + VinylRecord.margin * 2),
                  child: VinylRecord(
                    key: const ValueKey('vinyl-record'),
                    diameter: radius * 2,
                    label: label!,
                    playing: playing,
                    progress: fraction,
                    disc: disc,
                    accent: accent,
                    onSeek: onSeekFraction,
                    onTap: onTapRecord,
                  ),
                )
              else
                Positioned(
                  left: gutter,
                  top: centreY - radius,
                  width: radius * 2,
                  height: radius * 2,
                  child: artwork!(radius * 2),
                ),
              Positioned(
                left: controlsLeft,
                right: gutter,
                top: 4,
                bottom: 4,
                child: controls,
              ),
            ],
          ),
        );
      },
    );
  }
}
