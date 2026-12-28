import 'package:material_ui/material_ui.dart';

import '../documents/data/document_store.dart';

/// The paging options: one scroll of pages, or one page at a time.
class PagingChoice extends StatelessWidget {
  const PagingChoice({
    super.key,
    required this.paging,
    required this.onChanged,
  });

  final PagingMode paging;
  final ValueChanged<PagingMode> onChanged;

  @override
  Widget build(BuildContext context) {
    return SegmentedButton<PagingMode>(
      segments: const [
        ButtonSegment(
          value: PagingMode.continuous,
          icon: Icon(Icons.swap_vert),
          label: Text('Continuous'),
        ),
        ButtonSegment(
          value: PagingMode.page,
          icon: Icon(Icons.auto_stories_outlined),
          label: Text('Page by page'),
        ),
      ],
      selected: {paging},
      onSelectionChanged: (value) => onChanged(value.first),
    );
  }
}

/// The reading options sheet for Word and slides. The choice is kept for
/// this file type and applies at once through [onPaging].
Future<void> showReaderOptions(
  BuildContext context, {
  required PagingMode paging,
  required ValueChanged<PagingMode> onPaging,
}) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (sheet) {
      var current = paging;
      return StatefulBuilder(
        builder: (context, setSheet) => SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Reading options',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 16),
                const Text('Paging'),
                const SizedBox(height: 8),
                PagingChoice(
                  paging: current,
                  onChanged: (mode) {
                    setSheet(() => current = mode);
                    onPaging(mode);
                  },
                ),
                const SizedBox(height: 8),
                Text(
                  'These only change how pages are shown. The file is not '
                  'changed.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}
