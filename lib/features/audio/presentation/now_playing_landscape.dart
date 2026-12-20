import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../app/porta_theme.dart';
import 'now_playing_pull_up_bar.dart';
import 'vinyl_record.dart';

/// Now Playing for a screen that is wider than it is tall, such as a phone
/// held sideways.
///
/// A song with a cover plays on a record that sits on the left, partly off the
/// screen and reaching under the system bars: the cover is its label and turns
/// while the song plays, a tonearm rests on it, and turning it with a finger
/// seeks. The right side holds the title, the lyrics when there are some, the
/// seek bar, the transport and three round buttons for the Equalizer, Lyrics
/// and Queue. Those open as a sheet that rises from the bottom over the right
/// side, as in the portrait player, so the record keeps turning beside it. A
/// music video keeps a square picture in place of the record.
///
/// The layout fills the whole window; [insets] (the system bars and the
/// display cutout) only keep the controls clear of them.
class NowPlayingLandscape extends StatelessWidget {
  const NowPlayingLandscape({
    super.key,
    required this.details,
    required this.progress,
    required this.transport,
    required this.destination,
    required this.onSelect,
    required this.onCollapse,
    this.insets = EdgeInsets.zero,
    this.label,
    this.artwork,
    this.playing = false,
    this.disc = const Color(0xFF6B3A30),
    this.onTurnStart,
    this.onTurn,
    this.onTurnEnd,
    this.onTapRecord,
    this.lyrics,
    this.pane,
    this.sheet = const AlwaysStoppedAnimation<double>(1),
  }) : assert(
         label != null || artwork != null,
         'Give a record label or a square picture',
       );

  /// The system bars and display cutout the controls keep clear of.
  final EdgeInsets insets;

  /// The cover for the record's label, built for the label's diameter. When
  /// null the square [artwork] is shown instead.
  final Widget Function(double diameter)? label;

  /// A square picture in place of the record, for a music video.
  final Widget Function(double size)? artwork;

  /// Whether the song is playing: the record turns and the tonearm rests.
  final bool playing;

  /// The colour of the record.
  final Color disc;

  /// A finger started turning the record.
  final VoidCallback? onTurnStart;

  /// How many turns the finger has made so far (clockwise is positive).
  final ValueChanged<double>? onTurn;

  /// The finger lifted.
  final VoidCallback? onTurnEnd;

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

  /// The destination's content, shown in the sheet when one is open.
  final Widget? pane;

  /// How far the sheet has risen: 0 is out of sight, 1 is fully open.
  final Animation<double> sheet;

  static const _destinations = [
    (NowPlayingSheetKind.eq, Icons.tune_rounded, 'Equalizer'),
    (NowPlayingSheetKind.lyrics, Icons.lyrics_outlined, 'Lyrics'),
    (NowPlayingSheetKind.queue, Icons.queue_music_rounded, 'Queue'),
  ];

  Widget _destinationRow(BuildContext context, PortaPalette palette) {
    final colors = Theme.of(context).colorScheme;
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (final (kind, icon, name) in _destinations)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: IconButton(
              key: ValueKey('landscape-$name'),
              tooltip: name,
              isSelected: destination == kind,
              onPressed: () => onSelect(kind),
              style: IconButton.styleFrom(
                fixedSize: const Size.square(44),
                backgroundColor: destination == kind
                    ? colors.primary
                    : palette.raised.withValues(alpha: 0.7),
                foregroundColor: destination == kind
                    ? colors.onPrimary
                    : palette.text,
              ),
              icon: Icon(icon, size: 22),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = PortaPalette.of(context);
    final colors = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, bounds) {
        final height = bounds.maxHeight;
        final width = bounds.maxWidth;
        const gutter = 16.0;
        const minControls = 300.0;
        final record = label != null;
        // What is left inside the bars and the cutout.
        final innerTop = insets.top;
        final innerHeight = height - insets.top - insets.bottom;
        final controlsRight = gutter + insets.right;

        // The record: 0.6 of the height in radius puts its centre a little
        // left of the screen's edge-to-edge middle and crops its far side, as
        // a turntable seen close up. It reaches under the bars and the cutout.
        // It shrinks only when that would leave the controls too little room.
        var radius = height * 0.6;
        double controlsLeft;
        double centreX;
        double centreY;
        if (record) {
          centreX = radius * 0.63;
          final reach = radius * 1.02 + 24;
          if (centreX + reach + controlsRight + minControls > width) {
            radius = (width - controlsRight - minControls - 24) / 1.65;
            centreX = radius * 0.63;
          }
          centreY = height * 0.42;
          controlsLeft = centreX + radius * 1.02 + 24;
        } else {
          final square = math
              .min(innerHeight - 28, width * 0.34)
              .clamp(96.0, 380.0);
          centreX = insets.left + gutter + square / 2;
          centreY = innerTop + innerHeight / 2;
          controlsLeft = insets.left + gutter + square + 18;
          radius = square / 2;
        }

        final controls = Column(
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
            SizedBox(height: 52, child: _destinationRow(context, palette)),
          ],
        );

        // The sheet starts under the title row and reaches the bottom edge.
        final sheetTop = innerTop + 4 + 48;
        final sheetLeft = math.max(controlsLeft - 12, 0.0);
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
                    disc: disc,
                    onTurnStart: onTurnStart,
                    onTurn: onTurn,
                    onTurnEnd: onTurnEnd,
                    onTap: onTapRecord,
                  ),
                )
              else
                Positioned(
                  left: insets.left + gutter,
                  top: centreY - radius,
                  width: radius * 2,
                  height: radius * 2,
                  child: artwork!(radius * 2),
                ),
              Positioned(
                left: controlsLeft,
                right: controlsRight,
                top: innerTop + 4,
                bottom: insets.bottom + 4,
                child: controls,
              ),
              if (pane != null)
                Positioned(
                  left: sheetLeft,
                  right: 0,
                  top: sheetTop,
                  bottom: 0,
                  child: AnimatedBuilder(
                    animation: sheet,
                    builder: (context, child) => FractionalTranslation(
                      translation: Offset(0, 1 - sheet.value),
                      child: child,
                    ),
                    child: Material(
                      key: const ValueKey('landscape-pane'),
                      // Opaque, so the lyrics and controls under it do not
                      // show through.
                      color: Color.alphaBlend(
                        colors.primary.withValues(alpha: 0.12),
                        colors.surfaceContainerHigh,
                      ),
                      elevation: 6,
                      shadowColor: const Color(0xFF000000),
                      shape: const RoundedRectangleBorder(
                        borderRadius: BorderRadius.vertical(
                          top: Radius.circular(28),
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Padding(
                        padding: EdgeInsets.only(
                          left: 12,
                          right: controlsRight,
                          bottom: insets.bottom,
                        ),
                        child: pane,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
