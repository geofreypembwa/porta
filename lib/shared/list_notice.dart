import 'package:material_ui/material_ui.dart';

/// What a list shows instead of its rows: nothing to show, still loading, or
/// something went wrong. An icon, one sentence and at most a few actions.
class ListNotice extends StatelessWidget {
  const ListNotice(
    this.message, {
    super.key,
    this.icon = Icons.folder_open_outlined,
    this.actions = const [],
  }) : loading = false;

  /// Something could not be read. Give it a way to try again.
  const ListNotice.error(this.message, {super.key, this.actions = const []})
    : icon = Icons.error_outline,
      loading = false;

  const ListNotice.loading({super.key})
    : message = '',
      icon = Icons.folder_open_outlined,
      actions = const [],
      loading = true;

  final String message;
  final IconData icon;
  final List<Widget> actions;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    if (loading) return const Center(child: CircularProgressIndicator());
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 32,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 12),
            Text(message, textAlign: TextAlign.center),
            ...actions,
          ],
        ),
      ),
    );
  }
}
