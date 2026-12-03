import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import 'bottom_chrome.dart';

/// How much of a workspace header has been scrolled away, in logical pixels.
///
/// A drag down the list is first spent hiding the header, from its top edge
/// down: on Audio that is the title banner, then the category tabs, then the
/// collection chips and the status line. Only then does the list itself
/// scroll (and the shared bottom chrome start to hide, because it follows the
/// list). A drag up first brings back the bottom chrome, then the header, and
/// only then scrolls the list. The content under the finger never moves
/// faster than the finger, because the header gives back exactly the pixels
/// the list did not scroll.
class CollapsingHeaderController extends ChangeNotifier {
  CollapsingHeaderController(TickerProvider vsync)
    : _animation = AnimationController(
        vsync: vsync,
        lowerBound: 0,
        upperBound: double.infinity,
      ) {
    _animation.addListener(notifyListeners);
  }

  static const _settle = Duration(milliseconds: 180);

  final AnimationController _animation;
  double _extent = 0;
  bool _disposed = false;

  /// True when the platform asks for reduced motion: settling then jumps.
  bool reduceMotion = false;

  /// The header's full natural height, measured at layout.
  double get extent => _extent;

  /// Pixels currently hidden, from 0 to [extent].
  double get hidden => math.min(_animation.value, _extent);

  bool get fullyHidden => _extent > 0 && hidden >= _extent;

  /// Recorded by [CollapsingHeader] during layout. Does not notify: the
  /// header is already being laid out with the new height.
  void _measured(double extent) {
    _extent = extent;
  }

  /// Spends a user drag [offset] (positive when the finger moves down, that
  /// is towards the top of the list) on the header, and returns the part the
  /// list should still scroll.
  double _consume(double offset) {
    if (_disposed || _extent <= 0 || offset == 0) return offset;
    _animation.stop();
    final current = hidden;
    if (offset < 0) {
      final used = math.min(-offset, _extent - current);
      if (used <= 0) return offset;
      _animation.value = current + used;
      return offset + used;
    }
    final used = math.min(offset, current);
    if (used <= 0) return offset;
    _animation.value = current - used;
    return offset - used;
  }

  /// Shows the whole header.
  void show({bool animate = true}) {
    if (_disposed || hidden == 0) return;
    _animateTo(0, animate: animate);
  }

  /// Settles a partly hidden header on the nearer end.
  void settle() {
    if (_disposed || _animation.isAnimating) return;
    final current = hidden;
    if (current <= 0 || current >= _extent) return;
    _animateTo(current >= _extent / 2 ? _extent : 0);
  }

  void _animateTo(double target, {bool animate = true}) {
    if (!animate || reduceMotion) {
      _animation.value = target;
    } else {
      _animation.animateTo(
        target,
        duration: _settle,
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _animation.dispose();
    super.dispose();
  }
}

/// Scroll physics for the lists below a [CollapsingHeader]. Installed through
/// [ScrollConfiguration] so every vertical list in the workspace shares it;
/// horizontal scrolling (tab pages, chip rows) passes through unchanged.
class CollapsingHeaderPhysics extends ScrollPhysics {
  const CollapsingHeaderPhysics({
    required this.header,
    this.chrome,
    super.parent,
  });

  final CollapsingHeaderController header;

  /// The shared bottom chrome, revealed before the header on a drag up.
  final BottomChromeController? chrome;

  @override
  CollapsingHeaderPhysics applyTo(ScrollPhysics? ancestor) =>
      CollapsingHeaderPhysics(
        header: header,
        chrome: chrome,
        parent: buildParent(ancestor),
      );

  @override
  double applyPhysicsToUserOffset(ScrollMetrics position, double offset) {
    var remaining = offset;
    // Overscroll belongs to the list's own edge behaviour.
    if (position.axis == Axis.vertical && !position.outOfRange) {
      if (remaining > 0) remaining = chrome?.revealBy(remaining) ?? remaining;
      remaining = header._consume(remaining);
    }
    return super.applyPhysicsToUserOffset(position, remaining);
  }
}

/// Lays out [child] at its natural height and shows only its lower part,
/// [CollapsingHeaderController.hidden] pixels shorter, so the top of the
/// header disappears first. A relayout and a clip per frame; the child is
/// not rebuilt.
class CollapsingHeader extends StatelessWidget {
  const CollapsingHeader({
    super.key,
    required this.controller,
    required this.child,
  });

  final CollapsingHeaderController controller;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    controller.reduceMotion = MediaQuery.disableAnimationsOf(context);
    return ListenableBuilder(
      listenable: controller,
      // Only the semantics flag rebuilds; the render object relayouts itself.
      child: _CollapsingHeaderBox(controller: controller, child: child),
      builder: (context, box) =>
          ExcludeSemantics(excluding: controller.fullyHidden, child: box),
    );
  }
}

class _CollapsingHeaderBox extends SingleChildRenderObjectWidget {
  const _CollapsingHeaderBox({required this.controller, super.child});

  final CollapsingHeaderController controller;

  @override
  _RenderCollapsingHeader createRenderObject(BuildContext context) =>
      _RenderCollapsingHeader(controller);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderCollapsingHeader renderObject,
  ) => renderObject.controller = controller;
}

class _RenderCollapsingHeader extends RenderProxyBox {
  _RenderCollapsingHeader(this._controller);

  CollapsingHeaderController _controller;
  CollapsingHeaderController get controller => _controller;
  set controller(CollapsingHeaderController value) {
    if (value == _controller) return;
    if (attached) _controller.removeListener(markNeedsLayout);
    _controller = value;
    if (attached) _controller.addListener(markNeedsLayout);
    markNeedsLayout();
  }

  double _shift = 0;

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _controller.addListener(markNeedsLayout);
  }

  @override
  void detach() {
    _controller.removeListener(markNeedsLayout);
    super.detach();
  }

  @override
  void performLayout() {
    final child = this.child;
    if (child == null) {
      size = constraints.smallest;
      return;
    }
    child.layout(
      BoxConstraints(
        minWidth: constraints.minWidth,
        maxWidth: constraints.maxWidth,
      ),
      parentUsesSize: true,
    );
    final extent = child.size.height;
    _controller._measured(extent);
    _shift = math.min(_controller.hidden, extent);
    size = constraints.constrain(Size(child.size.width, extent - _shift));
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final child = this.child;
    if (child == null || size.height <= 0) return;
    if (_shift == 0) {
      layer = null;
      context.paintChild(child, offset);
      return;
    }
    layer = context.pushClipRect(
      needsCompositing,
      offset,
      Offset.zero & size,
      (context, offset) =>
          context.paintChild(child, offset.translate(0, -_shift)),
      oldLayer: layer as ClipRectLayer?,
    );
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    final child = this.child;
    if (child == null || !size.contains(position)) return false;
    return result.addWithPaintOffset(
      offset: Offset(0, -_shift),
      position: position,
      hitTest: (result, transformed) =>
          child.hitTest(result, position: transformed),
    );
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    transform.translateByDouble(0, -_shift, 0, 1);
  }

  @override
  Rect? describeApproximatePaintClip(RenderObject child) =>
      _shift == 0 ? null : Offset.zero & size;
}
