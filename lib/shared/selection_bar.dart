import 'package:material_ui/material_ui.dart';

/// The bar under a list while files are being selected.
class SelectionBar extends StatelessWidget {
  const SelectionBar({
    super.key,
    required this.count,
    required this.allSelected,
    required this.onCancel,
    required this.onToggleAll,
    required this.onActions,
  });

  final int count;
  final bool allSelected;
  final VoidCallback onCancel;
  final VoidCallback onToggleAll;

  /// Null when there is nothing to do with the selection.
  final VoidCallback? onActions;

  @override
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).colorScheme.surfaceContainer,
    child: SafeArea(
      top: false,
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
              child: Text(
                '$count selected',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            TextButton(
              onPressed: onToggleAll,
              child: Text(allSelected ? 'Select none' : 'Select all'),
            ),
            const SizedBox(width: 4),
            FilledButton(onPressed: onActions, child: const Text('Actions')),
            const SizedBox(width: 4),
          ],
        ),
      ),
    ),
  );
}
