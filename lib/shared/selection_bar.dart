import 'package:material_ui/material_ui.dart';

/// The bar shown while files are being selected, the same in every list.
class SelectionBar extends StatelessWidget {
  const SelectionBar({
    super.key,
    required this.count,
    required this.allSelected,
    required this.onCancel,
    required this.onToggleAll,
    this.onActions,
    this.buttons,
    this.atBottom = false,
  });

  final int count;
  final bool allSelected;
  final VoidCallback? onCancel;
  final VoidCallback? onToggleAll;

  /// Null when there is nothing to do with the selection.
  final VoidCallback? onActions;

  /// Shown instead of "Actions" where only one or two things can be done, as
  /// in Haven.
  final List<Widget>? buttons;

  /// Whether it sits at the bottom of the screen, clear of the system's bar.
  final bool atBottom;

  @override
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).colorScheme.surfaceContainer,
    child: SafeArea(
      top: false,
      bottom: atBottom,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
        child: Row(
          children: [
            IconButton(
              tooltip: 'Cancel selection',
              onPressed: onCancel,
              icon: const Icon(Icons.close),
            ),
            Expanded(
              child: Semantics(
                liveRegion: true,
                child: Text(
                  '$count selected',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
            ),
            // An icon: two text buttons would not fit on a narrow phone.
            IconButton(
              tooltip: allSelected ? 'Select none' : 'Select all',
              onPressed: onToggleAll,
              icon: Icon(allSelected ? Icons.deselect : Icons.select_all),
            ),
            const SizedBox(width: 4),
            ...?buttons,
            if (buttons == null)
              FilledButton(onPressed: onActions, child: const Text('Actions')),
            const SizedBox(width: 4),
          ],
        ),
      ),
    ),
  );
}
