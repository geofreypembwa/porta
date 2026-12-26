import 'package:material_ui/material_ui.dart';

/// Opens a list's filters. The badge and tooltip say how many are on, so a
/// shortened list is never a surprise. See ADR-010.
class FilterButton extends StatelessWidget {
  const FilterButton({
    super.key,
    required this.count,
    required this.onPressed,
    this.visualDensity,
  });

  /// How many separate filters are on.
  final int count;
  final VoidCallback onPressed;
  final VisualDensity? visualDensity;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: count > 0 ? 'Filter: $count on' : 'Filter',
    visualDensity: visualDensity,
    isSelected: count > 0,
    icon: const Icon(Icons.filter_list),
    // The tooltip says the count; a screen reader would otherwise call the
    // button by the number on the badge.
    selectedIcon: ExcludeSemantics(
      child: Badge.count(
        count: count,
        child: Icon(
          Icons.filter_list_alt,
          color: Theme.of(context).colorScheme.primary,
        ),
      ),
    ),
    onPressed: onPressed,
  );
}

/// The foot of a filter sheet: clear every choice, or show what they leave.
class FilterSheetActions extends StatelessWidget {
  const FilterSheetActions({
    super.key,
    required this.matching,
    required this.onClear,
    required this.onShow,
  });

  /// What the choices leave, such as "3 videos"; null when none is on.
  final String? matching;
  final VoidCallback onClear;
  final VoidCallback onShow;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      TextButton(
        onPressed: matching == null ? null : onClear,
        child: const Text('Clear'),
      ),
      const Spacer(),
      FilledButton(
        onPressed: onShow,
        child: Text(matching == null ? 'Show all' : 'Show $matching'),
      ),
    ],
  );
}
