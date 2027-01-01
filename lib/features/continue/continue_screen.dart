import 'package:material_ui/material_ui.dart';

import '../../shared/list_notice.dart';
import 'continue_actions.dart';
import 'continue_card.dart';
import 'continue_entries.dart';
import 'continue_settings_screen.dart';

/// Everything that can be continued, with a filter by kind and Clear all.
class ContinueScreen extends StatefulWidget {
  const ContinueScreen({super.key, required this.actions, this.kind});

  final ContinueActions actions;

  /// The filter to open with; null shows everything.
  final ContinueKind? kind;

  @override
  State<ContinueScreen> createState() => _ContinueScreenState();
}

class _ContinueScreenState extends State<ContinueScreen> {
  late ContinueKind? _kind = widget.kind;

  Future<void> _clear(List<ContinueEntry> entries) async {
    final what = _kind == null ? '' : ' ${_kind!.label.toLowerCase()}';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text('Clear all$what?'),
        content: Text(
          '${entries.length} saved ${entries.length == 1 ? 'place is' : 'places are'} forgotten. Your files are not changed.'
          '${entries.any((entry) => entry.queue) ? ' The music queue is cleared too.' : ''}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Clear all'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      widget.actions.remove(context, entries, 'Cleared.');
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.actions.source.listenable,
    builder: (context, _) {
      final entries = widget.actions.source.entries(kind: _kind);
      final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
      return Scaffold(
        appBar: AppBar(
          title: const Text('Continue'),
          actions: [
            IconButton(
              tooltip: 'Continue settings',
              icon: const Icon(Icons.tune),
              onPressed: () => ContinueSettingsScreen.open(context),
            ),
            TextButton(
              onPressed: entries.isEmpty ? null : () => _clear(entries),
              child: const Text('Clear all'),
            ),
          ],
        ),
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Wrap(
                spacing: 8,
                children: [
                  for (final kind in [null, ...ContinueKind.values])
                    ChoiceChip(
                      label: Text(kind?.label ?? 'All'),
                      selected: _kind == kind,
                      onSelected: (_) => setState(() => _kind = kind),
                    ),
                ],
              ),
            ),
            Expanded(
              child: entries.isEmpty
                  ? const ListNotice('Nothing in progress.')
                  : ListView.separated(
                      padding: const EdgeInsets.all(16),
                      itemCount: entries.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 10),
                      itemBuilder: (context, index) => SizedBox(
                        height: 148 + (scale - 1).clamp(0, 2) * 84,
                        child: ContinueCard(
                          entry: entries[index],
                          actions: widget.actions,
                        ),
                      ),
                    ),
            ),
          ],
        ),
      );
    },
  );
}
