import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../shared/dock_insets.dart';
import '../../shared/porta_page_route.dart';
import '../files/file_details.dart';
import '../files/file_operations.dart';
import '../library/library_view.dart' show LibraryCategory;
import 'bin.dart';
import 'bin_item.dart';
import 'delete_files.dart' show confirmRemoval;
import '../../shared/messages.dart';
import '../../shared/file_labels.dart';

Future<void> openBin(BuildContext context, Bin bin) =>
    Navigator.of(context)
        .push<void>(PortaPageRoute(builder: (_) => BinScreen(bin: bin)));

/// [items] by the day they were deleted, newest day and newest file first.
List<(DateTime day, List<BinItem>)> groupByDay(Iterable<BinItem> items) {
  final sorted = [...items]..sort((a, b) => b.deletedAt.compareTo(a.deletedAt));
  final days = <DateTime, List<BinItem>>{};
  for (final item in sorted) {
    days.putIfAbsent(_dayOf(item.deletedAt), () => []).add(item);
  }
  return [for (final MapEntry(:key, :value) in days.entries) (key, value)];
}

/// The calendar day of [time], in UTC so that every day is 24 hours long.
DateTime _dayOf(DateTime time) {
  final local = time.toLocal();
  return DateTime.utc(local.year, local.month, local.day);
}

/// How long files deleted on [day] still have, in calendar days.
String daysLeftLabel(DateTime day, DateTime now) {
  final left = BinItem.keepDays - _dayOf(now).difference(day).inDays;
  return switch (left) {
    <= 0 => 'Removed today',
    1 => '1 day left',
    _ => '$left days left',
  };
}

String _files(int count) => '$count ${count == 1 ? 'file' : 'files'}';

/// Asks first, then removes [items] from [bin] for good and says what
/// happened. [everything] says they are all the bin holds.
Future<void> removeFromBin(
  BuildContext context,
  Bin bin,
  List<BinItem> items, {
  required bool everything,
  bool single = false,
}) async {
  final sure = await confirmRemoval(
    context,
    title: everything ? 'Empty the bin?' : 'Delete for good?',
    message: single
        ? '“${items.single.name}” will be removed from this device. This '
              'cannot be undone.'
        : '${_files(items.length)} will be removed from this device. This '
              'cannot be undone.',
    confirm: everything ? 'Empty bin' : 'Delete for good',
  );
  if (!sure || !context.mounted) return;
  final result = await bin.removeForGood(items, dropUnreachable: single);
  if (!context.mounted) return;
  showMessage(
    context,
    [
      if (result.removed > 0 && result.unreachable == 0)
        single
            ? 'Deleted for good.'
            : bin.items.isEmpty
            ? 'The bin is empty.'
            : 'Deleted ${_files(result.removed)} for good.',
      if (result.unreachable > 0)
        single
            ? 'Taken off the list. Its storage is not connected, so the '
                  'file may still be there.'
            : '${_files(result.unreachable)} stayed in the bin: the storage '
                  'is not connected.',
      ?result.problem,
    ].join(' '),
  );
}

/// Every file the person deleted in PORTA, whatever its type. Each can be
/// restored or removed for good, and PORTA removes them itself after
/// [BinItem.keepDays] days.
class BinScreen extends StatefulWidget {
  const BinScreen({super.key, required this.bin});

  final Bin bin;

  @override
  State<BinScreen> createState() => _BinScreenState();
}

class _BinScreenState extends State<BinScreen> {
  LibraryCategory? _filter;

  Bin get _bin => widget.bin;

  @override
  void initState() {
    super.initState();
    unawaited(_bin.purgeExpired());
  }

  void _say(String message) {
    if (!mounted) return;
    showMessage(context, message);
  }

  Future<void> _restore(BinItem item) async {
    try {
      final restored = await _bin.restore(item);
      final name = restored.pathSegments.last;
      _say(
        restored == item.original
            ? 'Restored “${item.name}”.'
            : 'Restored as “$name”, because the old name was taken.',
      );
    } on FileOperationException catch (error) {
      _say(error.message);
    } on Exception {
      _say(FileOperationFailure.failed.message);
    }
  }

  Future<void> _removeForGood(List<BinItem> items, {bool all = false}) =>
      removeFromBin(
        context,
        _bin,
        items,
        everything: all && _shown == null,
        single: !all && items.length == 1,
      );

  List<LibraryCategory> get _kinds {
    final present = {for (final item in _bin.items) item.category};
    return [
      for (final kind in LibraryCategory.values)
        if (present.contains(kind)) kind,
    ];
  }

  /// The type being shown, or null for every type.
  LibraryCategory? get _shown {
    final kinds = _kinds;
    return kinds.length > 1 && kinds.contains(_filter) ? _filter : null;
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _bin,
    builder: (context, _) {
      final colors = Theme.of(context).colorScheme;
      final kinds = _kinds;
      final shown = _shown;
      final items = [
        for (final item in _bin.items)
          if (shown == null || item.category == shown) item,
      ];
      // One list of day headings and the files under them, built lazily.
      final rows = <Object>[
        for (final (day, files) in groupByDay(items)) ...[day, ...files],
      ];
      return Scaffold(
        appBar: AppBar(
          title: const Text('Bin'),
          actions: [
            if (items.isNotEmpty)
              TextButton(
                onPressed: () => unawaited(_removeForGood(items, all: true)),
                child: Text(
                  shown == null ? 'Empty bin' : 'Delete ${items.length}',
                ),
              ),
          ],
        ),
        body: SafeArea(
          bottom: false,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1060),
              child: items.isEmpty
                  ? const Padding(
                      padding: EdgeInsets.all(24),
                      child: Text(
                        'The bin is empty.',
                        textAlign: TextAlign.center,
                      ),
                    )
                  : ListView.builder(
                      padding: EdgeInsets.only(
                        bottom: 24 + bottomOverlayClearance(context),
                      ),
                      itemCount: rows.length + 1,
                      itemBuilder: (context, index) {
                        if (index > 0) {
                          final row = rows[index - 1];
                          if (row is DateTime) return _DayHeading(day: row);
                          final item = row as BinItem;
                          return _BinTile(
                            key: ValueKey(item.stored),
                            item: item,
                            onRestore: () => unawaited(_restore(item)),
                            onRemove: () => unawaited(_removeForGood([item])),
                          );
                        }
                        return Padding(
                          padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${_files(items.length)}. PORTA removes each '
                                'one ${BinItem.keepDays} days after you '
                                'deleted it. Until then the files wait in a '
                                'hidden folder on the same storage and still '
                                'take up space.',
                                style: TextStyle(
                                  color: colors.onSurfaceVariant,
                                ),
                              ),
                              if (kinds.length > 1) ...[
                                const SizedBox(height: 8),
                                Wrap(
                                  spacing: 8,
                                  children: [
                                    ChoiceChip(
                                      label: const Text('All'),
                                      selected: shown == null,
                                      onSelected: (_) =>
                                          setState(() => _filter = null),
                                    ),
                                    for (final kind in kinds)
                                      ChoiceChip(
                                        label: Text(kind.label),
                                        selected: shown == kind,
                                        onSelected: (_) =>
                                            setState(() => _filter = kind),
                                      ),
                                  ],
                                ),
                              ],
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ),
        ),
      );
    },
  );
}

/// "Yesterday · 29 days left", above the files deleted that day.
class _DayHeading extends StatelessWidget {
  const _DayHeading({required this.day});

  final DateTime day;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final now = DateTime.now();
    final name = switch (_dayOf(now).difference(day).inDays) {
      0 => 'Today',
      1 => 'Yesterday',
      _ => dateLabel(day),
    };
    return Semantics(
      header: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
        child: Row(
          children: [
            Expanded(child: Text(name, style: theme.textTheme.titleSmall)),
            Text(
              daysLeftLabel(day, now),
              style: theme.textTheme.labelLarge?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BinTile extends StatelessWidget {
  const _BinTile({
    super.key,
    required this.item,
    required this.onRestore,
    required this.onRemove,
  });

  final BinItem item;
  final VoidCallback onRestore;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final title = item.title ?? item.name;
    final folder = File.fromUri(item.original).parent.uri.pathSegments
        .where((segment) => segment.isNotEmpty)
        .lastOrNull;
    final details = [
      ?item.artist,
      if (item.bytes != null)
        FileDetails(name: '', byteLength: item.bytes).sizeLabel,
    ].join(' · ');
    return ListTile(
      leading: Icon(item.category.icon),
      title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        [
          if (details.isNotEmpty) details,
          if (folder != null) 'From $folder',
        ].join('\n'),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: 'Restore $title',
            icon: const Icon(Icons.restore_from_trash_outlined),
            onPressed: onRestore,
          ),
          IconButton(
            tooltip: 'Delete $title for good',
            icon: Icon(
              Icons.delete_forever_outlined,
              color: Theme.of(context).colorScheme.error,
            ),
            onPressed: onRemove,
          ),
        ],
      ),
    );
  }
}
