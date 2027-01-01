import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../app/porta_theme.dart';
import '../../shared/porta_brand.dart';

/// One place in the desktop sidebar.
class SidebarItem {
  const SidebarItem(this.label, this.icon, this.selectedIcon, this.onTap);

  final String label;
  final IconData icon;
  final IconData selectedIcon;
  final VoidCallback onTap;
}

/// The desktop navigation. Items are grouped; the group breaks are drawn as
/// dividers. It scrolls, so a short window never overflows.
class PortaSidebar extends StatelessWidget {
  const PortaSidebar({
    super.key,
    required this.groups,
    required this.selected,
    this.titles = const [],
  });

  /// The last group (Settings) stays at the bottom, so it is in reach however
  /// short the window is.
  final List<List<SidebarItem>> groups;

  /// Optional heading for each group, by index.
  final List<String?> titles;

  /// The label of the item for the page being shown, if it has one.
  final String? selected;

  @override
  Widget build(BuildContext context) {
    final palette = PortaPalette.of(context);
    // A short window draws the rows closer, so every section stays in sight.
    final compact = MediaQuery.sizeOf(context).height < 900;
    // Larger text gets a wider sidebar, so names are not broken in two, up to
    // a share of the window that leaves the page its room.
    final window = MediaQuery.sizeOf(context).width;
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final width = math.max(232.0, math.min(232 * scale, window * 0.3));
    return Semantics(
      container: true,
      label: 'Main navigation',
      child: Material(
        color: palette.surface,
        child: SizedBox(
          width: width,
          child: FocusTraversalGroup(
            child: Column(
              children: [
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                    children: [
                      Padding(
                        padding: compact
                            ? const EdgeInsets.fromLTRB(10, 4, 10, 6)
                            : const EdgeInsets.fromLTRB(10, 14, 10, 18),
                        child: const Align(
                          alignment: Alignment.centerLeft,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: PortaBrand(),
                          ),
                        ),
                      ),
                      for (
                        var group = 0;
                        group < groups.length - 1;
                        group++
                      ) ...[
                        if (group > 0)
                          Padding(
                            padding: EdgeInsets.symmetric(
                              vertical: compact ? 3 : 8,
                            ),
                            child: const Divider(height: 1),
                          ),
                        if (group < titles.length && titles[group] != null)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(12, 4, 0, 4),
                            child: Semantics(
                              header: true,
                              child: Text(
                                titles[group]!,
                                style: Theme.of(context).textTheme.labelSmall,
                              ),
                            ),
                          ),
                        for (final item in groups[group])
                          _SidebarTile(
                            item: item,
                            selected: item.label == selected,
                            compact: compact,
                          ),
                      ],
                    ],
                  ),
                ),
                const Divider(height: 1, indent: 12, endIndent: 12),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                  child: Column(
                    children: [
                      for (final item in groups.last)
                        _SidebarTile(
                          item: item,
                          selected: item.label == selected,
                          compact: compact,
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SidebarTile extends StatelessWidget {
  const _SidebarTile({
    required this.item,
    required this.selected,
    required this.compact,
  });

  final SidebarItem item;
  final bool selected;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final palette = PortaPalette.of(context);
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: Semantics(
        selected: selected,
        button: true,
        child: ListTile(
          dense: true,
          visualDensity: compact ? const VisualDensity(vertical: -4) : null,
          selected: selected,
          selectedTileColor: colors.primaryContainer,
          selectedColor: palette.accent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          leading: Icon(selected ? item.selectedIcon : item.icon),
          title: Text(
            item.label,
            style: TextStyle(
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
          onTap: item.onTap,
        ),
      ),
    );
  }
}
