import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../shared/file_labels.dart';
import '../bin/bin.dart';
import '../bin/bin_screen.dart';

/// Said after deleting: the bin is on the same storage, so nothing is freed
/// yet. Offers to empty it, which asks first.
class BinNote extends StatelessWidget {
  const BinNote(this.bin, {super.key});

  final Bin bin;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: bin,
    builder: (context, _) {
      final items = bin.items;
      // Deleted for good, or emptied since: nothing left to say.
      if (items.isEmpty) return const SizedBox.shrink();
      final bytes = binBytes(bin);
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Files in the bin still take space.'),
            Wrap(
              spacing: 8,
              children: [
                FilledButton.tonal(
                  onPressed: () => unawaited(
                    removeFromBin(context, bin, items, everything: true),
                  ),
                  child: Text(
                    bytes == 0
                        ? 'Empty bin'
                        : 'Empty bin to free ${sizeLabel(bytes)}',
                  ),
                ),
                TextButton(
                  onPressed: () => unawaited(openBin(context, bin)),
                  child: const Text('Open bin'),
                ),
              ],
            ),
          ],
        ),
      );
    },
  );
}

/// What the bin holds, in bytes: all of it, or what is [on] one storage.
int binBytes(Bin bin, {String? on}) => bin.items.fold(
  0,
  (sum, item) => on == null || item.stored.path.startsWith('$on/')
      ? sum + (item.bytes ?? 0)
      : sum,
);
