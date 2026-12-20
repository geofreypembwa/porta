import 'dart:math' as math;

import 'package:flutter/foundation.dart' show clampDouble;
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

/// A header that leaves with the content when the list is scrolled towards its
/// end and comes back the moment it is scrolled the other way, moving exactly
/// as far as the finger does.
///
/// Unlike Flutter's own floating header it never finishes the move by itself
/// when the finger lifts: it stays as shown, fully or partly, until the list is
/// scrolled again. It slides over the content, so the list below keeps
/// following the finger at its own speed.
class SliverQuickReturnHeader extends SingleChildRenderObjectWidget {
  const SliverQuickReturnHeader({super.key, required Widget child})
    : super(child: child);

  @override
  RenderObject createRenderObject(BuildContext context) =>
      RenderSliverQuickReturnHeader();
}

/// The render object behind [SliverQuickReturnHeader].
class RenderSliverQuickReturnHeader extends RenderSliverSingleBoxAdapter {
  RenderSliverQuickReturnHeader();

  double? _lastScrollOffset;

  // How far the header has been moved away from the start of the viewport: 0
  // is fully shown, the header's own extent is fully hidden.
  double _hidden = 0;

  double get _extent => child == null ? 0.0 : child!.size.height;

  /// How much of the header shows, from 0 to its full height. Exposed so a
  /// test can read the position without measuring pixels.
  double get shownExtent => _extent - _hidden;

  @override
  void performLayout() {
    final scrollOffset = constraints.scrollOffset;
    final last = _lastScrollOffset;
    child?.layout(constraints.asBoxConstraints(), parentUsesSize: true);
    final extent = _extent;
    if (last == null) {
      _hidden = scrollOffset;
    } else {
      // Positive when the list moved towards its start, so the header grows.
      final moved = last - scrollOffset;
      _hidden = clampDouble(
        _hidden - moved,
        0.0,
        math.min(scrollOffset, extent),
      );
      // Back at the very start of the list the header is simply in place.
      if (scrollOffset <= 0) _hidden = 0;
    }
    _hidden = clampDouble(_hidden, 0.0, extent);
    final paintExtent = extent - _hidden;
    geometry = SliverGeometry(
      paintOrigin: math.min(constraints.overlap, 0.0),
      scrollExtent: extent,
      paintExtent: clampDouble(
        paintExtent,
        0.0,
        constraints.remainingPaintExtent,
      ),
      // The list is laid out as if the header were an ordinary one at the
      // start, so it does not jump when the header slides over it.
      layoutExtent: clampDouble(
        extent - scrollOffset,
        0.0,
        constraints.remainingPaintExtent,
      ),
      maxPaintExtent: extent,
      hasVisualOverflow: true,
    );
    _lastScrollOffset = scrollOffset;
  }

  @override
  double childMainAxisPosition(covariant RenderObject child) =>
      geometry == null ? 0 : math.min(0, geometry!.paintExtent - _extent);

  @override
  void applyPaintTransform(RenderObject child, Matrix4 transform) {
    applyPaintTransformForBoxChild(child as RenderBox, transform);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final box = child;
    if (box == null || !geometry!.visible) return;
    context.paintChild(box, offset + Offset(0.0, childMainAxisPosition(box)));
  }
}
