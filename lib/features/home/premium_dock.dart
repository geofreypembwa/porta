import 'dart:ui' show ImageFilter;

import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:material_ui/material_ui.dart';

import '../../app/porta_theme.dart';
export '../../shared/dock_insets.dart'
    show DockOverlayScope, dockReservedHeight;

/// Returns whether a vertical scroll event should show (`true`) or hide
/// (`false`) the phone dock, or `null` when visibility should stay unchanged.
bool? dockVisibilityForScroll(ScrollNotification notification) {
  if (notification.metrics.axis != Axis.vertical) return null;
  if (notification is ScrollUpdateNotification &&
      notification.dragDetails != null &&
      notification.scrollDelta != null &&
      notification.scrollDelta != 0) {
    return notification.scrollDelta! < 0;
  }
  if (notification is UserScrollNotification) {
    return switch (notification.direction) {
      ScrollDirection.reverse => false,
      ScrollDirection.forward => true,
      ScrollDirection.idle => null,
    };
  }
  return null;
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
    final fillColor = palette.surface.withValues(alpha: dark ? .70 : .74);
    final borderColor = palette.border.withValues(alpha: dark ? .78 : .86);
    const radius = BorderRadius.all(Radius.circular(28));

    return Semantics(
      container: true,
      label: 'Main navigation',
      child: ClipRect(
        child: IgnorePointer(
          ignoring: !visible,
          child: AnimatedSlide(
            duration: animate ? const Duration(milliseconds: 220) : Duration.zero,
            curve: Curves.easeOutCubic,
            offset: visible ? Offset.zero : const Offset(0, 1.35),
            child: AnimatedOpacity(
              duration: animate ? const Duration(milliseconds: 160) : Duration.zero,
              opacity: visible ? 1 : 0,
              child: SafeArea(
                top: false,
                minimum: const EdgeInsets.fromLTRB(16, 8, 16, 10),
                child: SizedBox(
                  height: 76,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: radius,
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: dark ? .30 : .12),
                          blurRadius: 20,
                          offset: const Offset(0, 6),
                        ),
                      ],
                    ),
                    child: ClipRRect(
                      borderRadius: radius,
                      child: BackdropFilter(
                        filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: fillColor,
                            border: Border.all(color: borderColor),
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
    required this.text,
    required this.palette,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final IconData selectedIcon;
  final bool selected;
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
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              curve: Curves.easeOutCubic,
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
