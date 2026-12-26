import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../data/video_library.dart';
import '../data/video_store.dart';
import '../domain/smart_list.dart';
import '../domain/video_item.dart';
import '../video_services.dart';
import 'video_collections.dart';
import 'video_common.dart';
import 'video_list_view.dart';

/// The videos [list] holds right now.
List<VideoItem> smartListItems(
  SmartList list,
  VideoStore store,
  VideoLibrary library,
) => [
  for (final item in library.items)
    if (list.matches(
      item,
      details: store.details(item.reference),
      watched: store.watchState(item.reference) == WatchState.watched,
    ))
      item,
];

/// Asks for a smart list's name and rules; null when cancelled.
Future<SmartList?> editSmartList(BuildContext context, [SmartList? old]) =>
    showDialog<SmartList>(
      context: context,
      builder: (_) => _SmartListDialog(old: old),
    );

class _SmartListDialog extends StatefulWidget {
  const _SmartListDialog({this.old});

  final SmartList? old;

  @override
  State<_SmartListDialog> createState() => _SmartListDialogState();
}

class _SmartListDialogState extends State<_SmartListDialog> {
  late var _name = widget.old?.name ?? '';
  late var _words = widget.old?.words ?? '';
  late var _tag = widget.old?.tag ?? '';
  late var _stars = widget.old?.minStars ?? 0;
  late var _unwatched = widget.old?.unwatched ?? false;
  late var _min = widget.old?.minMinutes ?? 0;
  late var _max = widget.old?.maxMinutes ?? 0;

  Widget _field(
    String label,
    String value,
    ValueChanged<String> onChanged, {
    bool number = false,
  }) => TextFormField(
    initialValue: value,
    maxLength: number ? 4 : 80,
    keyboardType: number ? TextInputType.number : null,
    decoration: InputDecoration(labelText: label, counterText: ''),
    onChanged: (text) => setState(() => onChanged(text.trim())),
  );

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.old == null ? 'New smart list' : 'Smart list'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _field('Name', _name, (v) => _name = v),
          _field('Title contains', _words, (v) => _words = v),
          _field('Tag', _tag, (v) => _tag = v),
          DropdownButtonFormField<int>(
            initialValue: _stars,
            decoration: const InputDecoration(labelText: 'Stars'),
            items: [
              const DropdownMenuItem(value: 0, child: Text('Any')),
              for (var i = 1; i <= 5; i++)
                DropdownMenuItem(value: i, child: Text('$i or more')),
            ],
            onChanged: (value) => _stars = value ?? 0,
          ),
          _field(
            'At least (minutes)',
            _min == 0 ? '' : '$_min',
            (v) => _min = int.tryParse(v) ?? 0,
            number: true,
          ),
          _field(
            'At most (minutes)',
            _max == 0 ? '' : '$_max',
            (v) => _max = int.tryParse(v) ?? 0,
            number: true,
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Only unwatched'),
            value: _unwatched,
            onChanged: (value) => setState(() => _unwatched = value),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _name.isEmpty
            ? null
            : () => Navigator.pop(
                context,
                SmartList(
                  id: widget.old?.id ?? '',
                  name: _name,
                  words: _words,
                  tag: _tag,
                  minStars: _stars,
                  unwatched: _unwatched,
                  minMinutes: _min,
                  maxMinutes: _max,
                ),
              ),
        child: const Text('Save'),
      ),
    ],
  );
}

class SmartListScreen extends StatelessWidget {
  const SmartListScreen({super.key, required this.id});

  final String id;

  @override
  Widget build(BuildContext context) => videoLibraryBuilder(context, (
    context,
    library,
  ) {
    final store = VideoScope.of(context).store;
    final list = store.smartLists.where((list) => list.id == id).firstOrNull;
    if (list == null) return const Scaffold();
    return VideoPage(
      title: list.name,
      actions: [
        IconButton(
          tooltip: 'Edit rules',
          icon: const Icon(Icons.tune),
          onPressed: () async {
            final changed = await editSmartList(context, list);
            if (changed != null && context.mounted) {
              await runVideoAction(context, () => store.saveSmartList(changed));
            }
          },
        ),
        IconButton(
          tooltip: 'Delete list',
          icon: const Icon(Icons.delete_outline),
          onPressed: () async {
            if (await confirmVideoAction(
                  context,
                  title: 'Delete this list?',
                  message: 'Only the list goes. Your videos are not touched.',
                  confirm: 'Delete',
                ) &&
                context.mounted) {
              Navigator.of(context).pop();
              unawaited(store.deleteSmartList(id).catchError((Object _) {}));
            }
          },
        ),
      ],
      body: VideoListView(
        listKey: 'smart',
        items: smartListItems(list, store, library),
        continuous: true,
        emptyMessage: 'Nothing meets these rules yet.',
      ),
    );
  });
}
