import 'package:material_ui/material_ui.dart';

import '../../app/porta_theme.dart';
import '../../shared/porta_brand.dart';

/// Below this window height the sidebar packs its tiles tighter.
const briskSidebarCompactHeight = 560.0;

/// Below this one it also drops the group headings.
const briskSidebarBareHeight = 400.0;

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

  final List<List<SidebarItem>> groups;

  /// Optional heading for each group, by index.
  final List<String?> titles;

  /// The label of the item for the page being shown, if it has one.
  final String? selected;

  @override
  Widget build(BuildContext context) {
    final palette = PortaPalette.of(context);
    // A short window (a phone turned sideways) packs the list tighter so the
    // four libraries stay in view without scrolling the sidebar.
    final height = MediaQuery.sizeOf(context).height;
    final compact = height < briskSidebarCompactHeight;
    final bare = height < briskSidebarBareHeight;
    return Semantics(
      container: true,
      label: 'Main navigation',
      child: Material(
        color: palette.surface,
        child: SizedBox(
          width: 232,
          child: FocusTraversalGroup(
            child: ListView(
              padding: EdgeInsets.fromLTRB(12, compact ? 4 : 8, 12, 16),
              children: [
                Padding(
                  padding: compact
                      ? const EdgeInsets.fromLTRB(10, 6, 10, 8)
                      : const EdgeInsets.fromLTRB(10, 14, 10, 18),
                  child: const Align(
                    alignment: Alignment.centerLeft,
                    child: PortaBrand(),
                  ),
                ),
                for (var group = 0; group < groups.length; group++) ...[
                  if (group > 0)
                    Padding(
                      padding: EdgeInsets.symmetric(vertical: compact ? 4 : 8),
                      child: const Divider(height: 1),
                    ),
                  if (!bare && group < titles.length && titles[group] != null)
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
        ),
      ),
    );
  }
}

class _SidebarTile extends StatelessWidget {
  const _SidebarTile({
    required this.item,
    required this.selected,
    this.compact = false,
  });

  final SidebarItem item;
  final bool selected;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final palette = PortaPalette.of(context);
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.symmetric(vertical: compact ? 0 : 1),
      child: Semantics(
        selected: selected,
        button: true,
        child: ListTile(
          dense: true,
          visualDensity: compact ? VisualDensity.compact : null,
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
