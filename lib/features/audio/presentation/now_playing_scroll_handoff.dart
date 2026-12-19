import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

/// Lets the content of an open Now Playing destination (Lyrics, Equalizer) work
/// with the sheet's three heights without fighting it:
///
/// * below the full height the content does not scroll on its own, so a drag
///   on it moves the sheet (the sheet's own drag handling takes it);
/// * at the full height it scrolls normally, and a downward drag that starts
///   with the content at its very top lowers the sheet instead.
///
/// A part of the content that needs vertical drags for itself (the Equalizer
/// sliders) marks its pointer with [SheetScrollHandoff.keepPointer].
class SheetScrollHandoff extends StatefulWidget {
  const SheetScrollHandoff({
    super.key,
    required this.progress,
    required this.onDragBy,
    required this.onDragEnd,
    required this.child,
  });

  /// The sheet's open fraction; 1 is the full height.
  final Animation<double> progress;
  final ValueChanged<double> onDragBy;
  final ValueChanged<double> onDragEnd;
  final Widget child;

  /// The physics the content's vertical scroll view has to use: scrolling only
  /// at the full height. Null outside a [SheetScrollHandoff] (use the default).
  static ScrollPhysics? physicsOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_HandoffScope>()?.physics;

  /// The controller the content's vertical scroll view has to use.
  static ScrollController? controllerOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<_HandoffScope>()?.state._scroll;

  /// Called by content that keeps the vertical drag that starts at [pointer].
  static void keepPointer(BuildContext context, int pointer) => context
      .getInheritedWidgetOfExactType<_HandoffScope>()
      ?.state
      ._kept
      .add(pointer);

  @override
  State<SheetScrollHandoff> createState() => _SheetScrollHandoffState();
}

class _SheetScrollHandoffState extends State<SheetScrollHandoff> {
  final ScrollController _scroll = ScrollController();
  final Set<int> _kept = <int>{};
  VelocityTracker _velocity = VelocityTracker.withKind(PointerDeviceKind.touch);
  int? _pointer;
  Offset _travel = Offset.zero;
  bool _movedSheet = false;

  bool get _isFull => widget.progress.value >= 0.999;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _down(PointerDownEvent event) {
    if (_pointer != null) return;
    _pointer = event.pointer;
    _travel = Offset.zero;
    _movedSheet = false;
    _velocity = VelocityTracker.withKind(event.kind)
      ..addPosition(event.timeStamp, event.position);
  }

  void _move(PointerMoveEvent event) {
    if (event.pointer != _pointer || _kept.contains(event.pointer)) return;
    _velocity.addPosition(event.timeStamp, event.position);
    _travel += event.delta;
    final dy = event.delta.dy;
    if (_movedSheet) {
      // Once this gesture has taken the sheet it keeps it until the finger lifts.
      widget.onDragBy(dy);
      return;
    }
    // Only at the full height (below it the sheet's own drag handling owns the
    // gesture), only downward, only from the very top of the content, and only
    // once the drag is clearly vertical.
    if (!_isFull || _travel.dy < 8 || _travel.dy < _travel.dx.abs() * 1.5) {
      return;
    }
    if (_scroll.hasClients && _scroll.offset > 0.5) return;
    _movedSheet = true;
    widget.onDragBy(dy);
  }

  void _end(PointerEvent event) {
    if (event.pointer != _pointer) return;
    _pointer = null;
    _kept.remove(event.pointer);
    if (!_movedSheet) return;
    _movedSheet = false;
    final velocity = _velocity.getVelocity().pixelsPerSecond.dy;
    _velocity = VelocityTracker.withKind(PointerDeviceKind.touch);
    widget.onDragEnd(velocity);
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: _down,
    onPointerMove: _move,
    onPointerUp: _end,
    onPointerCancel: _end,
    child: AnimatedBuilder(
      animation: widget.progress,
      child: widget.child,
      // The scope is rebuilt as the sheet reaches or leaves full, so the
      // content's scroll view swaps its physics with it. (An explicit physics
      // on the scroll view: the primary scroll controller would put an
      // always-scrollable layer over a configured one.)
      builder: (context, child) => _HandoffScope(
        state: this,
        physics: _isFull
            ? const ClampingScrollPhysics()
            : const NeverScrollableScrollPhysics(),
        child: child!,
      ),
    ),
  );
}

class _HandoffScope extends InheritedWidget {
  const _HandoffScope({
    required this.state,
    required this.physics,
    required super.child,
  });

  final _SheetScrollHandoffState state;
  final ScrollPhysics physics;

  @override
  bool updateShouldNotify(_HandoffScope oldWidget) =>
      oldWidget.physics.runtimeType != physics.runtimeType;
}
