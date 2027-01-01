import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../library/browse_preferences.dart';
import '../../shared/back_steps.dart';
import '../../shared/selection_bar.dart';
import '../../shared/sort_sheet.dart';
import '../files/file_action_list.dart';
import '../audio/audio_services.dart';
import '../bin/delete_files.dart' show confirmRemoval;
import '../files/file_access.dart';
import '../files/file_actions.dart' show promptForName;
import '../files/file_route_message.dart';
import '../files/file_router.dart';
import '../files/viewer_for.dart';
import '../library/library_view.dart' show LibraryCategory;
import '../video/video_services.dart';
import 'haven_files.dart';
import 'haven_item.dart';
import 'move_to_haven.dart';
import '../../shared/messages.dart';
import '../../shared/file_labels.dart';

enum _Sort implements SortChoice {
  added('Date added', SortWords.date),
  name('Name', SortWords.text),
  size('Size', SortWords.size),
  type('File type', SortWords.text);

  const _Sort(this.label, this.words);

  @override
  final String label;
  @override
  final SortWords words;
}

/// Stops a file from Haven that is still playing.
Future<void> stopPrivatePlayback(
  AudioServices audio,
  VideoServices video,
) async {
  if (audio.controller.private) await audio.controller.stop();
  if (video.playback.private) await video.playback.stop();
}

/// The files in an open Haven.
class HavenList extends StatefulWidget {
  const HavenList({super.key, required this.files, required this.empty});

  final HavenFiles files;

  /// Shown when there is nothing in Haven.
  final Widget empty;

  @override
  State<HavenList> createState() => _HavenListState();
}

class _HavenListState extends State<HavenList> {
  LibraryCategory? _filter;
  late _Sort _sort =
      _Sort.values.asNameMap()[BrowsePreferences.shared
          .orderFor('haven')
          ?.$1] ??
      _Sort.added;
  late bool _descending =
      BrowsePreferences.shared.orderFor('haven')?.$2 ?? true;
  final _selected = <String>{};
  bool _opening = false;

  HavenFiles get _files => widget.files;

  @override
  void initState() {
    super.initState();
    if (!_files.loaded) {
      unawaited(
        _files.load().onError<Exception>(
          (_, _) => _say('PORTA could not read what is in Haven. Try again.'),
        ),
      );
    }
  }

  void _say(String message) {
    if (!mounted) return;
    showMessage(context, message);
  }

  Future<void> _open(HavenItem item) async {
    if (_opening) return;
    _opening = true;
    final audio = AudioScope.of(context);
    final video = VideoScope.of(context);
    final navigator = Navigator.of(context);
    try {
      final selected = await _files.open(item);
      final route = await routeFile(selected);
      // Haven may have locked meanwhile.
      if (!mounted) return;
      final viewer = viewerFor(route, selected, _noSubtitle);
      if (viewer == null) return _say(fileRouteMessage(item.details, route));
      final page = MaterialPageRoute<void>(builder: (_) => viewer);
      await navigator.push(page);
      // It plays only while its own screen is open.
      await stopPrivatePlayback(audio, video);
      await _files.closeViews();
    } on Exception {
      _say('PORTA could not open this file.');
    } finally {
      _opening = false;
    }
  }

  /// Choosing a file would leave PORTA, and Haven would lock.
  static Future<SelectedFile?> _noSubtitle() async => null;

  void _toggle(HavenItem item) => setState(() {
    if (!_selected.remove(item.id)) _selected.add(item.id);
  });

  Future<void> _moveOut(List<HavenItem> items) async {
    final stranded = <HavenItem>[];
    String? landedAs;
    final run = await runWithProgress(
      context,
      title: 'Moving out of Haven…',
      items: items,
      each: (item, progress, cancel) async {
        try {
          final landed = await _files.moveOut(
            item,
            onProgress: progress,
            cancel: cancel,
          );
          final name = landed.pathSegments.last;
          landedAs = name == item.name ? null : name;
        } on HavenMoveFailure catch (error) {
          if (error.folderGone) stranded.add(item);
          rethrow;
        }
      },
    );
    if (!mounted) return;
    setState(_selected.clear);
    if (stranded.isNotEmpty) return _offerDownloads(stranded, run);
    _tellMoved(run, single: items.length == 1, landedAs: landedAs);
  }

  void _tellMoved(HavenRun run, {required bool single, String? landedAs}) =>
      _say(
        [
          if (run.done > 0)
            single && landedAs != null
                ? 'Moved out as “$landedAs”, because the old name was taken.'
                : 'Moved ${havenFileCount(run.done)} out of Haven.',
          if (run.cancelled)
            run.done == 0 ? 'Nothing was moved.' : 'The rest stayed in Haven.',
          ?run.problem,
        ].join(' '),
      );

  Future<void> _offerDownloads(List<HavenItem> items, HavenRun run) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: const Text('Move to Downloads instead?'),
        content: Text(
          '${havenFileCount(items.length)} could not go back to the old '
          'folder. ${run.problem ?? ''}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('Keep in Haven'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Move to Downloads'),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    final downloads = await _files.phone.downloads();
    if (downloads == null || !mounted) return;
    final second = await runWithProgress(
      context,
      title: 'Moving out of Haven…',
      items: items,
      each: (item, progress, cancel) => _files.moveOut(
        item,
        folder: downloads,
        onProgress: progress,
        cancel: cancel,
      ),
    );
    if (mounted) _tellMoved(second, single: items.length == 1);
  }

  Future<void> _delete(List<HavenItem> items) async {
    final sure = await confirmRemoval(
      context,
      title: 'Delete for good?',
      message: items.length == 1
          ? '“${items.single.name}” will be removed from this device. It does '
                'not go to the bin. This cannot be undone.'
          : '${havenFileCount(items.length)} will be removed from this device. '
                'They do not go to the bin. This cannot be undone.',
      confirm: 'Delete for good',
    );
    if (!sure || !mounted) return;
    var done = 0;
    String? problem;
    for (final item in items) {
      try {
        await _files.deleteForGood(item);
        done++;
      } on HavenMoveFailure catch (error) {
        problem = error.message;
      }
    }
    if (!mounted) return;
    setState(_selected.clear);
    _say(
      [
        if (done > 0) 'Deleted ${havenFileCount(done)} for good.',
        ?problem,
      ].join(' '),
    );
  }

  Future<void> _rename(HavenItem item) async {
    final name = await promptForName(
      context,
      title: 'Rename file',
      label: 'File name',
      action: 'Rename',
      initial: item.name,
    );
    if (name == null || !mounted) return;
    try {
      await _files.rename(item, name);
    } on HavenMoveFailure catch (error) {
      _say(error.message);
    }
  }

  Future<void> _details(HavenItem item) => showDialog<void>(
    context: context,
    builder: (dialog) => AlertDialog(
      scrollable: true,
      title: const Text('File information'),
      content: Text(
        [
          item.name,
          item.details.sizeLabel,
          'In Haven since '
              '${dateLabel(item.addedAt)}',
          if (item.original case final original?)
            'From ${original.toFilePath()}',
        ].join('\n\n'),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog),
          child: const Text('Close'),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _files,
    builder: (context, _) {
      if (!_files.loaded) {
        return const Center(child: CircularProgressIndicator());
      }
      final all = _files.items;
      if (all.isEmpty) return widget.empty;
      final kinds = [
        for (final kind in LibraryCategory.values)
          if (all.any((item) => item.category == kind)) kind,
      ];
      final shown = kinds.length > 1 && kinds.contains(_filter)
          ? _filter
          : null;
      final items = [
        for (final item in all)
          if (shown == null || item.category == shown) item,
      ];
      int byName(HavenItem a, HavenItem b) =>
          a.name.toLowerCase().compareTo(b.name.toLowerCase());
      items.sort((a, b) {
        final order = switch (_sort) {
          _Sort.added => compareKnown(
            a.addedAt,
            b.addedAt,
            descending: _descending,
          ),
          _Sort.name => _descending ? byName(b, a) : byName(a, b),
          _Sort.size => compareKnown<num>(
            a.bytes,
            b.bytes,
            descending: _descending,
          ),
          _Sort.type => compareKnown(
            a.details.extension,
            b.details.extension,
            descending: _descending,
          ),
        };
        return order != 0 ? order : byName(a, b);
      });
      final chosen = [
        for (final item in all)
          if (_selected.contains(item.id)) item,
      ];
      // Back ends choosing before it leaves, and Haven locks on leaving.
      return BackHold(
        active: chosen.isNotEmpty,
        child: PopScope(
          canPop: chosen.isEmpty,
          onPopInvokedWithResult: (popped, _) {
            if (!popped) setState(_selected.clear);
          },
          child: Column(
            children: [
              if (chosen.isEmpty)
                _bar(items, kinds, shown)
              else
                _choice(chosen, items),
              Expanded(
                child: ListView.builder(
                  itemCount: items.length,
                  itemBuilder: (context, index) =>
                      _tile(items[index], choosing: chosen.isNotEmpty),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );

  Widget _bar(
    List<HavenItem> items,
    List<LibraryCategory> kinds,
    LibraryCategory? shown,
  ) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
    child: Row(
      children: [
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              spacing: 8,
              children: [
                if (kinds.length < 2)
                  Text(havenFileCount(items.length))
                else
                  for (final kind in [null, ...kinds])
                    ChoiceChip(
                      label: Text(kind?.label ?? 'All'),
                      selected: kind == shown,
                      onSelected: (_) => setState(() => _filter = kind),
                    ),
              ],
            ),
          ),
        ),
        SortButton(
          options: _Sort.values,
          sort: _sort,
          descending: _descending,
          changed: _sort != _Sort.added || !_descending,
          onChanged: (sort, descending) {
            setState(() {
              _sort = sort;
              _descending = descending;
            });
            // Only the order is kept, never a name; if it cannot be saved it
            // still holds for this visit.
            unawaited(
              BrowsePreferences.shared
                  .setOrder('haven', sort.name, descending)
                  .catchError((Object _) {}),
            );
          },
        ),
      ],
    ),
  );

  Widget _choice(List<HavenItem> chosen, List<HavenItem> shown) {
    final all = shown.every((item) => _selected.contains(item.id));
    return SelectionBar(
      count: chosen.length,
      allSelected: all,
      onCancel: () => setState(_selected.clear),
      onToggleAll: () => setState(() {
        for (final item in shown) {
          all ? _selected.remove(item.id) : _selected.add(item.id);
        }
      }),
      buttons: [
        IconButton(
          tooltip: 'Move out of Haven',
          onPressed: () => unawaited(_moveOut(chosen)),
          icon: const Icon(Icons.drive_file_move_outline),
        ),
        IconButton(
          tooltip: 'Delete for good',
          color: Theme.of(context).colorScheme.error,
          onPressed: () => unawaited(_delete(chosen)),
          icon: const Icon(Icons.delete_forever_outlined),
        ),
      ],
    );
  }

  Widget _tile(HavenItem item, {required bool choosing}) => ListTile(
    key: ValueKey(item.id),
    selected: _selected.contains(item.id),
    leading: Icon(
      _selected.contains(item.id) ? Icons.check_circle : item.category.icon,
    ),
    title: Text(item.name, maxLines: 1, overflow: TextOverflow.ellipsis),
    subtitle: Text(item.details.sizeLabel),
    onTap: () => choosing ? _toggle(item) : unawaited(_open(item)),
    onLongPress: () => _toggle(item),
    trailing: choosing
        ? null
        : PopupMenuButton<Future<void> Function()>(
            tooltip: 'More options for ${item.name}',
            onSelected: (action) => unawaited(action()),
            itemBuilder: (_) => [
              PopupMenuItem(
                value: () => _open(item),
                child: const Text('Open'),
              ),
              PopupMenuItem(
                value: () => _moveOut([item]),
                child: const Text('Move out of Haven'),
              ),
              PopupMenuItem(
                value: () => _rename(item),
                child: Text(FileAction.rename.label),
              ),
              PopupMenuItem(
                value: () => _details(item),
                child: Text(FileAction.info.label),
              ),
              PopupMenuItem(
                value: () => _delete([item]),
                child: const Text('Delete for good'),
              ),
            ],
          ),
  );
}
