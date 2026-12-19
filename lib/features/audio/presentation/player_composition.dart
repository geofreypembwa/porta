import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

const _compactHeaderHeight = 112.0;

// The compact header and the Mini-Player share one row, measured from the
// real Mini-Player: a 44 dp cover 12 dp in, the text at 68, and previous,
// play and next (3 x 48 dp plus 4 dp) against the right edge.
const _compactArtworkSize = 44.0;
const _compactTransportWidth = 152.0;
const _rowTextLeft = 68.0;
const _rowTextHeight = 42.0;

/// Space kept between the text and the transport row beside it.
const _laneGap = 8.0;

/// Time row (16), gap (4) and the 40 dp slider. Anything shorter drops the
/// time row, so the full-screen block must be at least this tall.
const expandedProgressHeight = 60.0;

@immutable
class PlayerCompositionGeometry {
  const PlayerCompositionGeometry({
    required this.artwork,
    required this.metadata,
    required this.progress,
    required this.transport,
    required this.destination,
  });

  final Rect artwork;
  final Rect metadata;
  final Rect progress;
  final Rect transport;
  final Rect destination;

  static PlayerCompositionGeometry resolve(
    Size size,
    double destinationProgress, {
    double routeProgress = 1.0,
    Rect? sourceRect,
    double halfProgress = 0.65,
  }) {
    final destinationT = destinationProgress.clamp(0.0, 1.0).toDouble();
    final routeT = routeProgress.clamp(0.0, 1.0).toDouble();
    final width = size.width;
    final height = size.height;
    final artSize = math
        // Keep the expanded transport inside short landscape viewports too;
        // the destination selector may consume the Scaffold's bottom slot.
        .min(math.min(width - 48, height * 0.5), height - 342)
        .clamp(120.0, 446.0)
        .toDouble();
    final expandedArtwork = Rect.fromLTWH(
      (width - artSize) / 2,
      20,
      artSize,
      artSize,
    );
    final compactArtwork = const Rect.fromLTWH(
      12,
      12,
      _compactArtworkSize,
      _compactArtworkSize,
    );

    final expandedMetadata = Rect.fromLTWH(
      24,
      expandedArtwork.bottom + 26,
      width - 48,
      136,
    );
    final compactMetadata = Rect.fromLTWH(
      _rowTextLeft,
      13,
      math.max(0, width - _rowTextLeft - _compactTransportWidth - _laneGap),
      _rowTextHeight,
    );

    final expandedProgress = Rect.fromLTWH(
      24,
      expandedMetadata.bottom + 26,
      width - 48,
      expandedProgressHeight,
    );
    final compactProgress = Rect.fromLTWH(12, 72, width - 24, 28);

    final expandedTransport = Rect.fromLTWH(
      24,
      expandedProgress.bottom + 22,
      width - 48,
      72,
    );
    final compactTransport = Rect.fromLTWH(
      width - _compactTransportWidth,
      10,
      _compactTransportWidth - 4,
      48,
    );

    final expanded = PlayerCompositionGeometry(
      artwork: expandedArtwork,
      metadata: expandedMetadata,
      progress: expandedProgress,
      transport: expandedTransport,
      destination: Rect.fromLTWH(0, height, width, 0),
    );
    final compact = PlayerCompositionGeometry(
      artwork: compactArtwork,
      metadata: compactMetadata,
      progress: compactProgress,
      transport: compactTransport,
      destination: Rect.fromLTWH(
        0,
        _compactHeaderHeight,
        width,
        height - _compactHeaderHeight,
      ),
    );

    if (routeT < 1.0) {
      final source = sourceRect ?? Rect.fromLTWH(0, height - 76, width, 76);
      final mini = PlayerCompositionGeometry(
        artwork: Rect.fromLTWH(
          source.left + 12,
          source.top + 12,
          _compactArtworkSize,
          _compactArtworkSize,
        ),
        metadata: Rect.fromLTWH(
          source.left + _rowTextLeft,
          source.top + 13,
          math.max(
            0,
            source.width - _rowTextLeft - _compactTransportWidth - _laneGap,
          ),
          _rowTextHeight,
        ),
        progress: Rect.fromLTWH(source.left, source.top, source.width, 2),
        transport: Rect.fromLTWH(
          source.right - _compactTransportWidth,
          source.top + 10,
          _compactTransportWidth - 4,
          48,
        ),
        destination: Rect.fromLTWH(source.left, source.bottom, source.width, 0),
      );
      // The route runs from the Mini-Player (0) to expanded (1); the
      // arrangement runs from expanded (0) to its compact form, so it is
      // played backwards.
      final arranged = _arrange(expanded, mini, 1 - routeT, progress: false);
      return PlayerCompositionGeometry(
        artwork: arranged.artwork,
        metadata: arranged.metadata,
        progress: arranged.progress,
        transport: arranged.transport,
        destination: _lerpRect(mini.destination, expanded.destination, routeT),
      );
    }

    // The destination's top follows the finger 1:1.
    double destinationTop(double t) =>
        ui.lerpDouble(height, _compactHeaderHeight, t)!;
    final half = halfProgress.clamp(0.2, 0.9).toDouble();

    // Half: a smaller cover on the left with the title beside it, then the
    // progress bar and the controls, all above the destination. The cover takes
    // whatever height is left over.
    final room = destinationTop(half);
    const pad = 12.0;
    const halfGap = 12.0;
    // 20 dp stays under the controls, then the destination's dots begin.
    final halfArt =
        (room - pad - halfGap - expandedProgressHeight - halfGap - 72 - 20)
            .clamp(64.0, 220.0)
            .toDouble();
    final halfArtwork = Rect.fromLTWH(20, pad, halfArt, halfArt);
    const halfTextHeight = 122.0;
    final halfMetadata = Rect.fromLTWH(
      halfArtwork.right + 16,
      pad + math.max(0, (halfArt - halfTextHeight) / 2),
      math.max(0, width - halfArtwork.right - 16 - 24),
      halfTextHeight,
    );
    final halfProgressRect = Rect.fromLTWH(
      24,
      halfArtwork.bottom + halfGap,
      width - 48,
      expandedProgressHeight,
    );
    final halfTransport = Rect.fromLTWH(
      24,
      halfProgressRect.bottom + halfGap,
      width - 48,
      72,
    );
    final halfKey = PlayerCompositionGeometry(
      artwork: halfArtwork,
      metadata: halfMetadata,
      progress: halfProgressRect,
      transport: halfTransport,
      destination: Rect.fromLTWH(0, room, width, height - room),
    );

    // Rest to half, then half to the compact header: two stretches of the one
    // drag, each with its own arrangement.
    final arranged = destinationT <= half
        ? _arrange(expanded, halfKey, destinationT / half, progress: true)
        : _arrange(
            halfKey,
            compact,
            (destinationT - half) / (1 - half),
            progress: true,
            lane: true,
          );
    // The destination takes the space the player releases, so it follows the
    // finger but never covers an element that has not made room yet.
    final lowest = [
      arranged.artwork.bottom,
      arranged.metadata.bottom,
      arranged.progress.bottom,
      arranged.transport.bottom,
    ].reduce(math.max);
    final top = math.min(
      height,
      math.max(destinationTop(destinationT), lowest + 8),
    );
    return PlayerCompositionGeometry(
      artwork: arranged.artwork,
      metadata: arranged.metadata,
      progress: arranged.progress,
      transport: arranged.transport,
      destination: Rect.fromLTWH(0, top, width, height - top),
    );
  }

  /// Arranges the elements between [from] and [to] at [t] (0 to 1).
  ///
  /// Every element follows the same [t], but each on its own curve, so the
  /// cover shrinks first, the text and transport slide into their lane next
  /// and the progress bar settles last. Where two elements would meet, the
  /// one that has to make way is pushed clear, so every intermediate frame is
  /// a real layout rather than elements drawn through each other. All of
  /// the pushes vanish at both ends, so the end layouts are exact.
  static ({Rect artwork, Rect metadata, Rect progress, Rect transport})
  _arrange(
    PlayerCompositionGeometry from,
    PlayerCompositionGeometry to,
    double t, {
    required bool progress,
    // Whether the transport row is moving into the compact header's lane, which
    // is when the progress bar has to give up its right end.
    bool lane = false,
  }) {
    // The cover leads the drag from expanded to the compact header, and the
    // text follows it.
    // The text and the transport row settle into their lane during the first
    // third, so everything that follows happens beside a free lane.
    final laneT = _smooth(t / 0.3);
    final rise = _smooth(t);
    double mix(double a, double b, double v) => ui.lerpDouble(a, b, v)!;

    // The cover shrinks and slides sideways early, so the text can sit beside
    // it sooner, but it travels vertically in step with the drag, so it
    // neither lags the finger nor passes the text on its way down.
    Rect artworkAt(double tt) {
      final c = 1 - math.pow(1 - tt, 3).toDouble();
      return Rect.fromLTWH(
        mix(from.artwork.left, to.artwork.left, c),
        mix(from.artwork.top, to.artwork.top, tt),
        mix(from.artwork.width, to.artwork.width, c),
        mix(from.artwork.height, to.artwork.height, c),
      );
    }

    double textLeftAt(double tt) => mix(
      from.metadata.left,
      to.metadata.left,
      1 - math.pow(1 - tt, 2).toDouble(),
    );

    final artwork = artworkAt(t);

    // Text: slides sideways early and rises late, so it stays under the cover
    // until the cover is small enough to sit beside it.
    final textLeft = textLeftAt(t);
    final textRight = mix(from.metadata.right, to.metadata.right, laneT);
    final textHeight = mix(from.metadata.height, to.metadata.height, t);
    final mixTop = mix(from.metadata.top, to.metadata.top, t);
    // While the text overlaps the cover sideways it has to stay under it. The
    // moment it clears the cover it is free to rise, but rising at once would
    // pop it up by the cover's whole height, so from that moment it eases up
    // to its place over the rest of the way.
    var clearAt = 1.0;
    var clearFromStart = false;
    for (var i = 0; i <= 40; i++) {
      final tt = i / 40;
      if (textLeftAt(tt) - artworkAt(tt).right >= 6) {
        clearAt = tt;
        clearFromStart = i == 0;
        break;
      }
    }
    final heldTop = math.max(mixTop, artwork.bottom + 8);
    final textTop = clearFromStart
        ? mixTop
        : t <= clearAt
        ? heldTop
        : ui.lerpDouble(
            heldTop,
            mixTop,
            _smooth((t - clearAt) / (1 - clearAt)),
          )!;
    final metadata = Rect.fromLTWH(
      textLeft,
      textTop,
      math.max(0, textRight - textLeft),
      textHeight,
    );

    // Transport: narrows into its lane first, then rises beside the text.
    final controlsRight = mix(from.transport.right, to.transport.right, t);
    // Never narrower than previous, play and next at their own size.
    final controlsLeft = math.min(
      mix(from.transport.left, to.transport.left, laneT),
      controlsRight - (_compactTransportWidth - 4),
    );
    final controlsHeight = mix(from.transport.height, to.transport.height, t);
    final controlsFloor = math.max(
      _below(metadata, controlsLeft),
      _below(artwork, controlsLeft),
    );
    var transport = Rect.fromLTWH(
      controlsLeft,
      math.max(mix(from.transport.top, to.transport.top, rise), controlsFloor),
      math.max(0, controlsRight - controlsLeft),
      controlsHeight,
    );

    // Progress: rises under the text. The transport row has to pass it on its
    // way up, so the bar gives up the transport's lane while that happens,
    // and takes it back gradually once the row is clear.
    var barTop = mix(from.progress.top, to.progress.top, t);
    final barHeight = mix(from.progress.height, to.progress.height, t);
    var barRight = mix(from.progress.right, to.progress.right, t);
    if (progress) {
      barTop = math.max(barTop, metadata.bottom + 8);
    }
    if (progress && lane) {
      final gap = transport.top >= barTop
          ? transport.top - (barTop + barHeight)
          : barTop - transport.bottom;
      final band = transport.top >= barTop ? 16.0 : 12.0;
      final touching = (1 - gap / band).clamp(0.0, 1.0);
      final planned = _smooth(t / 0.2) * (1 - _smooth((t - 0.7) / 0.3));
      final laneEdge = math.min(to.transport.left - 12, transport.left - 8);
      barRight = mix(
        barRight,
        math.min(barRight, laneEdge),
        math.max(touching, planned),
      );
    }
    final bar = Rect.fromLTRB(
      mix(from.progress.left, to.progress.left, t),
      barTop,
      barRight,
      barTop + barHeight,
    );
    // Between two stacked layouts the controls stay under the bar all the way.
    if (progress && !lane && transport.top < bar.bottom + 8) {
      transport = transport.shift(Offset(0, bar.bottom + 8 - transport.top));
    }

    return (
      artwork: artwork,
      metadata: metadata,
      progress: bar,
      transport: transport,
    );
  }

  /// The lowest an element at [left] may start so as to stay under [above]:
  /// it only has to once it is not already clear of it sideways.
  static double _below(Rect above, double left) =>
      above.bottom + 8 - 4000 * ((left - above.right) / 6).clamp(0.0, 1.0);

  static double _smooth(double x) {
    final v = x.clamp(0.0, 1.0);
    return v * v * (3 - 2 * v);
  }

  static Rect _lerpRect(Rect from, Rect to, double t) => Rect.fromLTRB(
    ui.lerpDouble(from.left, to.left, t)!,
    ui.lerpDouble(from.top, to.top, t)!,
    ui.lerpDouble(from.right, to.right, t)!,
    ui.lerpDouble(from.bottom, to.bottom, t)!,
  );
}

class PlayerCompositionLayout extends StatelessWidget {
  const PlayerCompositionLayout({
    super.key,
    required this.progress,
    this.routeProgress = 1.0,
    this.sourceRect,
    required this.artwork,
    required this.metadata,
    required this.progressBlock,
    required this.transport,
    required this.destination,
    this.immersion = 0,
    this.bleedTop,
    this.halfProgress = 0.65,
  });

  /// The progress at which a destination rests half open; the player has its own
  /// arrangement there.
  final double halfProgress;

  /// 0 for the cover as a card, 1 for the cover as a tall picture from the top
  /// of the screen ([bleedTop], in this layout's own coordinates, which is
  /// above the layout because the screen starts above it) down to just above
  /// the title. Nothing below it moves.
  final double immersion;
  final double? bleedTop;

  final double progress;
  final double routeProgress;
  final Rect? sourceRect;
  final Widget artwork;
  final Widget metadata;
  final Widget progressBlock;
  final Widget transport;
  final Widget destination;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final geometry = PlayerCompositionGeometry.resolve(
        Size(constraints.maxWidth, constraints.maxHeight),
        progress,
        routeProgress: routeProgress,
        sourceRect: sourceRect,
        halfProgress: halfProgress,
      );
      final top = bleedTop;
      final immersion = this.immersion.clamp(0.0, 1.0);
      // Full width, from the top of the screen to a little above the title.
      final bleed = top == null
          ? null
          : Rect.fromLTRB(
              0,
              top,
              constraints.maxWidth,
              geometry.metadata.top - 12,
            );
      final artworkRect = bleed == null || immersion <= 0
          ? geometry.artwork
          : Rect.lerp(geometry.artwork, bleed, immersion)!;
      return Stack(
        // The growing card does the clipping: while the player rises out of
        // the Mini-Player its pieces start below this box.
        clipBehavior: Clip.none,
        children: [
          // The destination is the content revealed by the transforming
          // player. It must be behind the shared player elements; painting it
          // on top would turn the compact header into an overlay and make the
          // artwork appear to move while the composition is actually covered.
          Positioned.fromRect(
            rect: geometry.destination,
            child: KeyedSubtree(
              key: const ValueKey('player-composition-destination'),
              child: destination,
            ),
          ),
          Positioned.fromRect(
            rect: artworkRect,
            child: KeyedSubtree(
              key: const ValueKey('player-composition-artwork'),
              child: artwork,
            ),
          ),
          // A light veil at the very top, so the status bar and the header
          // read over any picture.
          if (bleed != null)
            Positioned.fromRect(
              rect: bleed,
              child: IgnorePointer(
                child: DecoratedBox(
                  key: const ValueKey('player-composition-scrim'),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.black.withValues(alpha: 0.38 * immersion),
                        Colors.black.withValues(alpha: 0),
                      ],
                      stops: const [0, 0.26],
                    ),
                  ),
                ),
              ),
            ),
          Positioned.fromRect(
            rect: geometry.metadata,
            child: KeyedSubtree(
              key: const ValueKey('player-composition-metadata'),
              child: metadata,
            ),
          ),
          Positioned.fromRect(
            rect: geometry.progress,
            child: KeyedSubtree(
              key: const ValueKey('player-composition-progress'),
              child: progressBlock,
            ),
          ),
          Positioned.fromRect(
            rect: geometry.transport,
            child: KeyedSubtree(
              key: const ValueKey('player-composition-transport'),
              child: transport,
            ),
          ),
        ],
      );
    },
  );
}

/// Scales the square cover [size] dp wide so that it covers its box, which is
/// the box itself while that is square and the whole screen once the cover is
/// full-bleed (the sides are cropped, like the card's own picture).
///
/// [builder] is told the scale and the fraction of the square's width that is
/// visible, for the things that depend on them.
class BleedFit extends StatelessWidget {
  const BleedFit({
    super.key,
    required this.size,
    required this.builder,
    this.clip = false,
  });

  final double size;

  /// Crop to the box. Off for the card, so its soft shadow can spill out.
  final bool clip;
  final Widget Function(BuildContext context, double scale, double visible)
  builder;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final scale =
          math.max(constraints.maxWidth, constraints.maxHeight) / size;
      final visible = (constraints.maxWidth / (size * scale)).clamp(0.0, 1.0);
      return ClipRect(
        clipBehavior: clip ? Clip.hardEdge : Clip.none,
        child: OverflowBox(
          alignment: Alignment.center,
          minWidth: 0,
          minHeight: 0,
          maxWidth: double.infinity,
          maxHeight: double.infinity,
          child: Transform.scale(
            scale: scale,
            child: SizedBox.square(
              dimension: size,
              child: builder(context, scale, visible),
            ),
          ),
        ),
      );
    },
  );
}
