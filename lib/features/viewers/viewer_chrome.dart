import 'package:material_ui/material_ui.dart';

import '../files/file_details.dart';

class FileFacts extends StatelessWidget {
  const FileFacts(this.file, {super.key});

  final FileDetails file;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 12,
    runSpacing: 6,
    children: [
      Text('Extension: ${file.extension ?? 'None'}'),
      Text('Size: ${file.sizeLabel}'),
      if (file.category case final category?)
        Text('Category: ${category.label}'),
    ],
  );
}

class ViewerAppBar extends StatelessWidget implements PreferredSizeWidget {
  const ViewerAppBar({
    super.key,
    required this.file,
    required this.format,
    this.actions = const [],
    this.subtitle,
    this.facts = const [],
    this.showInfo = true,
  });

  final FileDetails file;
  final String format;
  final List<Widget> actions;

  /// A short line under the file name, such as "3 of 24".
  final String? subtitle;

  /// Extra labelled facts for the information dialog.
  final List<(String, String)> facts;

  /// False when the screen offers File information in its own menu.
  final bool showInfo;

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  @override
  Widget build(BuildContext context) => AppBar(
    title: subtitle == null
        ? Text(file.name, maxLines: 1, overflow: TextOverflow.ellipsis)
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(file.name, maxLines: 1, overflow: TextOverflow.ellipsis),
              Text(
                subtitle!,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
    actions: [
      ...actions,
      if (showInfo)
        IconButton(
          tooltip: 'File information',
          icon: const Icon(Icons.info_outline),
          onPressed: () =>
              showFileInformation(context, file, format: format, facts: facts),
        ),
    ],
  );
}

/// What PORTA knows about an open file, with any extra labelled [facts].
Future<void> showFileInformation(
  BuildContext context,
  FileDetails file, {
  required String format,
  List<(String, String)> facts = const [],
}) => showDialog<void>(
  context: context,
  builder: (context) => AlertDialog(
    title: const Text('File information'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SelectableText(file.name),
          const SizedBox(height: 12),
          Text('Detected format: $format'),
          const SizedBox(height: 8),
          FileFacts(file),
          for (final (label, value) in facts) ...[
            const SizedBox(height: 8),
            Text('$label: $value'),
          ],
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Close'),
      ),
    ],
  ),
);

class ViewerStatus extends StatelessWidget {
  const ViewerStatus.error(this.message, {super.key}) : loading = false;
  const ViewerStatus.loading(this.message, {super.key}) : loading = true;

  final String message;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Semantics(
          liveRegion: true,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (loading)
                const CircularProgressIndicator()
              else
                Icon(Icons.info_outline, color: colors.error),
              const SizedBox(height: 12),
              Text(message, textAlign: TextAlign.center),
            ],
          ),
        ),
      ),
    );
  }
}
