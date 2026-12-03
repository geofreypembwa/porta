import 'package:material_ui/material_ui.dart';

import '../../app/porta_theme.dart';

/// The phone-first primary navigation surface.
///
/// It deliberately floats above the page instead of becoming part of the
/// content surface. Hiding while scrolling is handled by the shared bottom
/// chrome (`PortaBottomChrome`), which moves the dock and the mini-players
/// together.
class PremiumDock extends StatelessWidget {
  const PremiumDock({
    super.key,
    required this.selectedIndex,
    required this.onSelected,
  });

  /// The dock's height above the system navigation area, including its
  /// top margin.
  static const height = 84.0;

  /// The least space kept below the dock when the system reserves none.
  static const _bottomMargin = 10.0;

  final int selectedIndex;
  final ValueChanged<int> onSelected;

  static const destinations = [
    ('Home', Icons.home_outlined, Icons.home),
    ('Browse', Icons.folder_outlined, Icons.folder),
    ('Recent', Icons.schedule_outlined, Icons.schedule),
    ('More', Icons.more_horiz, Icons.more_horiz),
  ];

  @override
  Widget build(BuildContext context) {
    final palette = PortaPalette.of(context);
    final text = Theme.of(context).textTheme;
    // The system navigation area (gesture bar or buttons) is added below the
    // dock rather than taken out of it, so the destinations never overflow
    // on phones with a tall navigation bar.
    final inset = MediaQuery.paddingOf(context).bottom;
    return Semantics(
      container: true,
      label: 'Main navigation',
      child: SizedBox(
        height: height + (inset > _bottomMargin ? inset : _bottomMargin),
        child: SafeArea(
          top: false,
          minimum: const EdgeInsets.fromLTRB(16, 8, 16, _bottomMargin),
          child: Material(
            color: palette.surface.withValues(alpha: .96),
            elevation: 12,
            shadowColor: Colors.black.withValues(alpha: .28),
            borderRadius: BorderRadius.circular(28),
            clipBehavior: Clip.antiAlias,
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: Border.all(color: palette.border),
                borderRadius: BorderRadius.circular(28),
              ),
              child: Row(
                children: [
                  for (var index = 0; index < destinations.length; index++)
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
