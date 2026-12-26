import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/scheduler.dart' show SchedulerBinding, SchedulerPhase;
import 'package:material_ui/material_ui.dart';

import '../../app/porta_theme.dart';
import '../../shared/porta_motion.dart';
export '../../shared/dock_insets.dart'
    show DockOverlayScope, dockReservedHeight;

/// Tracks scroll travel so the phone dock hides on a deliberate downward
/// gesture and returns on a short upward one, without flickering.
class DockScrollVisibility extends ChangeNotifier {
  DockScrollVisibility({this.hideTravel = 24, this.showTravel = 14});

  final double hideTravel;
  final double showTravel;

  bool _visible = true;
  bool _disposed = false;
  double _travel = 0;

  bool get visible => _visible;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  /// Feeds a scroll event. Returns `true` when visibility changed.
  bool handle(ScrollNotification notification) {
    if (notification.metrics.axis != Axis.vertical) return false;
    final metrics = notification.metrics;
    if (metrics.pixels <= 0 || metrics.maxScrollExtent <= 0) {
      _travel = 0;
      return _set(true);
    }
    if (notification is ScrollStartNotification) {
      _travel = 0;
      return false;
    }
    if (notification is! ScrollUpdateNotification) return false;
    final delta = notification.scrollDelta ?? 0;
    if (delta == 0) return false;
    if (delta.sign != _travel.sign) _travel = 0;
    _travel += delta;
    if (_travel > hideTravel && metrics.pixels > 0) {
      return _set(false);
    }
    if (_travel < -showTravel) return _set(true);
    return false;
  }

  /// Shows the dock and clears gesture travel, such as after a tab change.
  void show() {
    _travel = 0;
    _set(true);
  }

  bool _set(bool value) {
    if (_visible == value) return false;
    _visible = value;
    final phase = SchedulerBinding.instance.schedulerPhase;
    if (phase == SchedulerPhase.persistentCallbacks ||
        phase == SchedulerPhase.midFrameMicrotasks) {
      // Scroll notifications can arrive while lists are being laid out.
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (!_disposed) notifyListeners();
      });
    } else {
      notifyListeners();
    }
    return true;
  }
}

/// The phone-first primary navigation surface.
///
/// It floats over scrolled content with a theme-matched translucent backdrop
/// blur so content passing behind remains softly visible.
class PremiumDock extends StatelessWidget {
  const PremiumDock({
    super.key,
    required this.selectedIndex,
    required this.onSelected,
    required this.visible,
  });

  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final bool visible;

  static const destinations = [
    ('Home', Icons.home_outlined, Icons.home),
    ('Browse', Icons.folder_outlined, Icons.folder),
    ('Recent', Icons.schedule_outlined, Icons.schedule),
    ('More', Icons.more_horiz, Icons.more_horiz),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = PortaPalette.of(context);
    final text = theme.textTheme;
    final dark = theme.brightness == Brightness.dark;
    final animate = !MediaQuery.disableAnimationsOf(context);
    final padding = MediaQuery.paddingOf(context);
    final viewPadding = MediaQuery.viewPaddingOf(context);
    const radius = BorderRadius.all(Radius.circular(28));

    return Semantics(
      container: true,
      label: 'Main navigation',
      child: ClipRect(
        child: IgnorePointer(
          ignoring: !visible,
          child: AnimatedSlide(
            duration: animate ? PortaMotion.standard : Duration.zero,
            curve: PortaMotion.enter,
            offset: visible ? Offset.zero : const Offset(0, 1.35),
            child: AnimatedOpacity(
              duration: animate ? PortaMotion.quick : Duration.zero,
              opacity: visible ? 1 : 0,
              child: MediaQuery.removePadding(
                context: context,
                removeTop: true,
                removeBottom: true,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    math.max(16.0, padding.left),
                    8.0,
                    math.max(16.0, padding.right),
                    math.max(10.0, viewPadding.bottom),
                  ),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 76),
                    child: ClipRRect(
                      borderRadius: radius,
                      child: BackdropFilter(
                        filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            // Cards of any colour pass behind, so the dock is
                            // nearly solid: its labels keep 4.5:1.
                            color: palette.surface.withValues(
                              alpha: dark ? .90 : .92,
                            ),
                            borderRadius: radius,
                          ),
                          child: Material(
                            type: MaterialType.transparency,
                            child: Row(
                              children: [
                                for (
                                  var index = 0;
                                  index < destinations.length;
                                  index++
                                )
                                  Expanded(
                                    child: _DockDestination(
                                      label: destinations[index].$1,
                                      icon: destinations[index].$2,
                                      selectedIcon: destinations[index].$3,
                                      selected: selectedIndex == index,
                                      animate: animate,
                                      text: text,
                                      palette: palette,
                                      onTap: () => onSelected(index),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DockDestination extends StatelessWidget {
  const _DockDestination({
    required this.label,
    required this.icon,
    required this.selectedIcon,
    required this.selected,
    required this.animate,
    required this.text,
    required this.palette,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final IconData selectedIcon;
  final bool selected;
  final bool animate;
  final TextTheme text;
  final PortaPalette palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: selected,
    label: label,
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AnimatedContainer(
              duration: animate ? PortaMotion.quick : Duration.zero,
              curve: PortaMotion.enter,
              padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 5),
              decoration: BoxDecoration(
                color: selected
                    ? palette.accent.withValues(alpha: .17)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(15),
              ),
              child: Icon(
                selected ? selectedIcon : icon,
                color: selected ? palette.accent : palette.muted,
                size: 23,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: text.labelSmall?.copyWith(
                color: selected ? palette.accent : palette.muted,
                fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
