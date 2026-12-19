import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

const _compactHeaderHeight = 112.0;
const _compactArtworkSize = 48.0;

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
      72,
      12,
      math.max(0, width - 72 - 180),
      48,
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
    final compactTransport = Rect.fromLTWH(width - 180, 12, 168, 48);

    final destination = Rect.fromLTWH(
      0,
      ui.lerpDouble(height, _compactHeaderHeight, destinationT)!,
      width,
      ui.lerpDouble(0, height - _compactHeaderHeight, destinationT)!,
    );

    final expanded = PlayerCompositionGeometry(
      artwork: expandedArtwork,
      metadata: expandedMetadata,
      progress: expandedProgress,
      transport: expandedTransport,
      destination: destination,
    );
    final compact = PlayerCompositionGeometry(
      artwork: compactArtwork,
      metadata: compactMetadata,
      progress: compactProgress,
      transport: compactTransport,
      destination: destination,
    );

    if (routeT < 1.0) {
      final source = sourceRect ?? Rect.fromLTWH(0, height - 76, width, 76);
      final mini = PlayerCompositionGeometry(
        artwork: Rect.fromLTWH(
          source.left + 12,
          source.top + 10,
          _compactArtworkSize,
          _compactArtworkSize,
        ),
        metadata: Rect.fromLTWH(
          source.left + 68,
          source.top + 10,
          math.max(0, source.width - 68 - 180),
          48,
        ),
        progress: Rect.fromLTWH(source.left, source.top, source.width, 2),
        transport: Rect.fromLTWH(source.right - 180, source.top + 10, 168, 48),
        destination: Rect.fromLTWH(source.left, source.bottom, source.width, 0),
      );
      return PlayerCompositionGeometry(
        artwork: _lerpRect(mini.artwork, expanded.artwork, routeT),
        metadata: _lerpRect(mini.metadata, expanded.metadata, routeT),
        progress: _lerpRect(mini.progress, expanded.progress, routeT),
        transport: _lerpRect(mini.transport, expanded.transport, routeT),
        destination: _lerpRect(mini.destination, expanded.destination, routeT),
      );
    }

    return PlayerCompositionGeometry(
      artwork: _lerpRect(expanded.artwork, compact.artwork, destinationT),
      metadata: _lerpRect(expanded.metadata, compact.metadata, destinationT),
      progress: _lerpRect(expanded.progress, compact.progress, destinationT),
      transport: _lerpRect(expanded.transport, compact.transport, destinationT),
      destination: destination,
    );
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
  });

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
      );
      return Stack(
        clipBehavior: Clip.hardEdge,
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
            rect: geometry.artwork,
            child: KeyedSubtree(
              key: const ValueKey('player-composition-artwork'),
              child: artwork,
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
