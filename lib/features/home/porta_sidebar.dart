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
    return Semantics(
      container: true,
      label: 'Main navigation',
      child: Material(
        color: palette.surface,
        child: SizedBox(
          width: 232,
          child: FocusTraversalGroup(
            child: Column(
              children: [
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                    children: [
                      const Padding(
                        padding: EdgeInsets.fromLTRB(10, 14, 10, 18),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: PortaBrand(),
                        ),
                      ),
                      for (
                        var group = 0;
                        group < groups.length - 1;
                        group++
                      ) ...[
                        if (group > 0)
                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: 8),
                            child: Divider(height: 1),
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
  const _SidebarTile({required this.item, required this.selected});

  final SidebarItem item;
  final bool selected;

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
