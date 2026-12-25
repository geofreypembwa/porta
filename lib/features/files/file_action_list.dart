import 'dart:async';

import 'package:material_ui/material_ui.dart';

/// Every action PORTA offers for a file: one word, one icon and one place in
/// the menu, whatever section the file is shown in. The order here is the
/// order on screen; see ADR-010.
enum FileAction {
  favorite('Add to Favorites', Icons.star_outline_rounded),
  unfavorite('Remove from Favorites', Icons.star_rounded),
  playlist('Add to playlist', Icons.playlist_add),
  collection('Add to a collection', Icons.collections_bookmark_outlined),
  share('Share', Icons.share_outlined),
  openWith('Open with…', Icons.open_in_new),
  print('Print', Icons.print_outlined),
  convert('Convert to PDF', Icons.picture_as_pdf_outlined),
  pdfTools(
    'PDF tools…',
    Icons.handyman_outlined,
    note: 'Split, make smaller, pictures, text.',
  ),
  copy('Copy to…', Icons.file_copy_outlined),
  move('Move to…', Icons.drive_file_move_outlined),
  rename('Rename file', Icons.drive_file_rename_outline),
  locate('Locate in storage', Icons.folder_open_outlined),
  info('File information', Icons.info_outline),
  haven('Move to Haven', Icons.lock_outline),
  delete(
    'Delete…',
    Icons.delete_outline,
    note: 'Move to the bin, or delete for good.',
  );

  const FileAction(this.label, this.icon, {this.note});

  final String label;
  final IconData icon;

  /// A second line, where the word alone does not say enough.
  final String? note;
}

/// What each action does. An action that cannot work is left out. Each answers
/// whether it was carried out, so a selection knows when to end.
typedef FileActions = Map<FileAction, Future<bool> Function()>;

/// [actions] in the shared order.
List<MapEntry<FileAction, Future<bool> Function()>> inOrder(
  FileActions actions,
) =>
    actions.entries.toList()
      ..sort((a, b) => a.key.index.compareTo(b.key.index));

/// [actions] as menu rows, in the shared order. [close] closes the menu, and
/// runs before the action does.
List<Widget> fileActionTiles(
  BuildContext context,
  FileActions actions, {
  required VoidCallback close,
  Map<FileAction, String> notes = const {},
}) => [
  for (final MapEntry(key: action, value: run) in inOrder(actions))
    ListTile(
      key: ValueKey(action),
      leading: Icon(
        action.icon,
        color: action == FileAction.delete
            ? Theme.of(context).colorScheme.error
            : null,
      ),
      title: Text(action.label),
      subtitle: switch (notes[action] ?? action.note) {
        final note? => Text(note, maxLines: 1, overflow: TextOverflow.ellipsis),
        null => null,
      },
      onTap: () {
        close();
        unawaited(run());
      },
    ),
];
