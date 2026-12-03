import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Height of the floating phone dock footprint, including bottom safe padding
/// beyond its 10dp resting margin.
double dockReservedHeight(BuildContext context) =>
    8.0 + 76.0 + math.max(10.0, MediaQuery.viewPaddingOf(context).bottom);

/// Bottom scroll clearance needed for scrollable tails to rise above any active
/// floating dock and bottom mini-player overlay.
double bottomOverlayClearance(BuildContext context) => math.max(
  DockOverlayScope.insetOf(context),
  MediaQuery.paddingOf(context).bottom,
);

/// Communicates floating phone dock geometry and visibility to overlaid scroll
/// containers and compact mini-players.
class DockOverlayScope extends InheritedWidget {
  const DockOverlayScope({
    super.key,
    required this.visible,
    required this.inset,
    required super.child,
  });

  final bool visible;
  final double inset;

  static DockOverlayScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DockOverlayScope>();

  /// Reserved bottom clearance so scrollable tails can scroll completely clear
  /// of the floating dock.
  static double insetOf(BuildContext context) =>
      maybeOf(context)?.inset ?? 0;

  /// Bottom offset currently occupied by a visible dock, used to lift
  /// compact mini-players above the dock when shown.
  static double visibleInsetOf(BuildContext context) {
    final scope = maybeOf(context);
    return scope != null && scope.visible ? scope.inset : 0;
  }

  @override
  bool updateShouldNotify(DockOverlayScope oldWidget) =>
      visible != oldWidget.visible || inset != oldWidget.inset;
}
