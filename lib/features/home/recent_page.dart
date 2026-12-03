import 'package:material_ui/material_ui.dart';

import '../library/library_view.dart';
import '../library/local_library.dart';
import 'browse_page.dart';

/// Asks before clearing the Recent list. Favorites and collections are kept.
Future<bool> confirmClearHistory(BuildContext context) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Clear recent history?'),
        content: const Text(
          'Your files, Favorites and collections will be kept.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Clear'),
          ),
        ],
      ),
    ) ==
    true;

/// The Recent files tab with confirmed history clearing.
class RecentPage extends StatelessWidget {
  const RecentPage({
    super.key,
    required this.desktop,
    required this.files,
    required this.rememberRecent,
    required this.onSearch,
    required this.onSettings,
    required this.onClearHistory,
    required this.onOpen,
    required this.onMenu,
    required this.onPick,
    required this.onBatch,
  });

  final bool desktop;
  final List<LibraryFile> files;
  final bool rememberRecent;
  final VoidCallback onSearch;
  final VoidCallback onSettings;
  final VoidCallback? onClearHistory;
  final ValueChanged<LibraryFile> onOpen;
  final ValueChanged<LibraryFile> onMenu;
  final VoidCallback onPick;
  final Future<bool> Function(List<LibraryFile>) onBatch;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      HomeTabHeader(
        title: 'Recent files',
        desktop: desktop,
        onSearch: onSearch,
        onSettings: onSettings,
        // An icon keeps the heading on one line on phones.
        trailing: IconButton(
          tooltip: 'Clear history',
          onPressed: onClearHistory,
          icon: const Icon(Icons.delete_sweep_outlined),
        ),
      ),
      const SizedBox(height: 16),
      LibraryView(
        files: files,
        onOpen: onOpen,
        onMenu: onMenu,
        emptyMessage: rememberRecent
            ? 'Nothing here yet.'
            : 'Recent history is off.',
        openPicker: onPick,
        onBatch: onBatch,
      ),
    ],
  );
}
