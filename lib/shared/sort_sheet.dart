import 'package:material_ui/material_ui.dart';

/// What the two directions of an order mean, in plain words. See ADR-010.
enum SortWords {
  text('A to Z', 'Z to A'),
  date('Oldest first', 'Newest first', bigEndFirst: true),
  size('Smallest first', 'Largest first', bigEndFirst: true),
  length('Shortest first', 'Longest first', bigEndFirst: true),
  count('Fewest first', 'Most first', bigEndFirst: true),
  position('First to last', 'Last to first');

  const SortWords(this.ascending, this.descending, {this.bigEndFirst = false});

  final String ascending;
  final String descending;

  /// Whether picking this order starts with the newest, largest or most: the
  /// usual reason to pick it.
  final bool bigEndFirst;

  String of({required bool descending}) =>
      descending ? this.descending : ascending;
}

/// One way to order a list. Each section's own list of orders is an enum that
/// implements this; the enum's name is what is saved, the label what is shown.
abstract interface class SortChoice {
  String get label;
  SortWords get words;
}

/// Compares two values in either direction. One that is not known comes last
/// both ways, rather than counting as the smallest.
int compareKnown<T extends Comparable<Object>>(
  T? a,
  T? b, {
  required bool descending,
}) => switch ((a, b)) {
  (null, null) => 0,
  (null, _) => 1,
  (_, null) => -1,
  (final a?, final b?) => descending ? b.compareTo(a) : a.compareTo(b),
};

/// Opens the sort sheet. The tooltip says the order that is on.
class SortButton<T extends SortChoice> extends StatelessWidget {
  const SortButton({
    super.key,
    required this.options,
    required this.sort,
    required this.descending,
    required this.onChanged,
    this.changed = false,
    this.visualDensity,
  });

  final List<T> options;
  final T sort;
  final bool descending;
  final void Function(T sort, bool descending) onChanged;

  /// Marks the button when the list is in another order than its own default.
  final bool changed;
  final VisualDensity? visualDensity;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: 'Sort: ${sort.label}, ${sort.words.of(descending: descending)}',
    visualDensity: visualDensity,
    isSelected: changed,
    icon: const Icon(Icons.sort),
    selectedIcon: Icon(
      Icons.sort,
      color: Theme.of(context).colorScheme.primary,
    ),
    onPressed: () => showSortSheet(
      context,
      options: options,
      sort: sort,
      descending: descending,
      onChanged: onChanged,
    ),
  );
}

/// Asks how to sort a list. The list follows at once and the sheet stays open;
/// choosing the current order again turns it around.
Future<void> showSortSheet<T extends SortChoice>(
  BuildContext context, {
  required List<T> options,
  required T sort,
  required bool descending,
  required void Function(T sort, bool descending) onChanged,
}) {
  var current = sort;
  var down = descending;
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheet) => StatefulBuilder(
      builder: (sheet, setSheet) {
        void choose(T next, bool nextDown) {
          setSheet(() {
            current = next;
            down = nextDown;
          });
          onChanged(next, nextDown);
        }

        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(sheet).height * 0.85,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 12, 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Sort by',
                          style: Theme.of(sheet).textTheme.titleMedium,
                        ),
                      ),
                      TextButton(
                        onPressed: () => Navigator.pop(sheet),
                        child: const Text('Done'),
                      ),
                    ],
                  ),
                ),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final option in options)
                        ListTile(
                          dense: true,
                          title: Text(option.label),
                          leading: Icon(
                            option == current
                                ? Icons.radio_button_checked
                                : Icons.radio_button_unchecked,
                          ),
                          selected: option == current,
                          trailing: option == current
                              ? Text(option.words.of(descending: down))
                              : null,
                          onTap: () => choose(
                            option,
                            option == current
                                ? !down
                                : option.words.bigEndFirst,
                          ),
                        ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: SegmentedButton<bool>(
                    showSelectedIcon: false,
                    segments: [
                      ButtonSegment(
                        value: false,
                        icon: const Icon(Icons.arrow_upward, size: 18),
                        label: Text(current.words.ascending),
                      ),
                      ButtonSegment(
                        value: true,
                        icon: const Icon(Icons.arrow_downward, size: 18),
                        label: Text(current.words.descending),
                      ),
                    ],
                    selected: {down},
                    onSelectionChanged: (value) => choose(current, value.first),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}
