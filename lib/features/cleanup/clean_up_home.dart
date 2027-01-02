import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../shared/dock_insets.dart';
import '../../shared/file_labels.dart';
import '../../shared/porta_page_route.dart';
import '../bin/bin.dart';
import '../bin/bin_screen.dart';
import '../device_library/device_library.dart';
import '../library/local_library.dart';
import 'bin_note.dart';
import 'clean_up_data.dart';
import 'file_list_screen.dart';
import 'identical_screen.dart';
import 'storage_bar.dart';

/// A card that opens a screen another part of PORTA already has.
class CleanUpTool {
  const CleanUpTool({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.open,
    this.measure,
  });

  final String title;
  final String subtitle;
  final IconData icon;

  /// Loads what the screen needs, then gives it.
  final Future<Widget> Function() open;

  /// What the screen would offer, where that can be told beforehand.
  final Future<Gain> Function()? measure;
}

/// What takes up space across every kind of file, and where to free it.
/// Nothing here deletes by itself.
class CleanUpHome extends StatefulWidget {
  const CleanUpHome({
    super.key,
    required this.data,
    required this.bin,
    required this.library,
    required this.onOpen,
    this.onChanged,
    this.tools = const [],
    this.shrink,
  });

  final CleanUpData data;
  final Bin bin;
  final LocalLibrary library;
  final ValueChanged<LibraryFile> onOpen;

  /// Called after files were deleted, so lists reload.
  final VoidCallback? onChanged;
  final List<CleanUpTool> tools;

  /// Saves a smaller copy of a photo or PDF, and gives where it is.
  final Future<Uri?> Function(BuildContext context, LibraryFile file)? shrink;

  @override
  State<CleanUpHome> createState() => _CleanUpHomeState();
}

class _CleanUpHomeState extends State<CleanUpHome> {
  _Looked? _view;
  var _looking = false;
  var _again = false;

  @override
  void initState() {
    super.initState();
    widget.bin.addListener(_look);
    widget.data.device?.addListener(_deviceChanged);
    _look();
    // Files added since the last scan would be missing from every list here.
    if (widget.data.wholeStorage) {
      unawaited(widget.data.device!.refreshIfOlder(const Duration(minutes: 1)));
    }
  }

  @override
  void dispose() {
    widget.bin.removeListener(_look);
    widget.data.device?.removeListener(_deviceChanged);
    super.dispose();
  }

  /// A scan reports again and again, so the files are counted once it is done.
  void _deviceChanged() {
    if (widget.data.device!.running && _view != null) {
      setState(() {});
    } else {
      _look();
    }
  }

  void _look() => unawaited(_ask());

  /// One look at a time: what changes meanwhile is looked at once more.
  Future<void> _ask() async {
    if (_looking) {
      _again = true;
      return;
    }
    _looking = true;
    try {
      do {
        _again = false;
        final view = await _measure();
        if (!mounted) return;
        setState(() => _view = view);
      } while (_again);
    } finally {
      _looking = false;
    }
  }

  /// A card whose size cannot be told is shown without one.
  Future<T?> _try<T>(Future<T> Function() measure) async {
    try {
      return await measure();
    } on Exception {
      return null;
    }
  }

  Future<_Looked> _measure() async {
    final data = widget.data;
    Future<Gain?> of(Future<List<LibraryFile>> Function() load) =>
        _try(() async => gainOf(await load()));
    final (summary, kinds, gains) = await (
      _try(() async => data.wholeStorage ? data.device!.summary() : null),
      _try(() async => data.wholeStorage ? null : data.kindBytes()),
      Future.wait([
        of(() => data.largest(null)),
        of(() => data.downloads()),
        of(() => data.screenshots()),
        of(data.empty),
        for (final tool in widget.tools)
          tool.measure == null ? Future.value(null) : _try(tool.measure!),
      ]),
    ).wait;
    return _Looked(summary, kinds ?? summary?.bytes ?? const {}, gains);
  }

  /// Opens [screen] and looks again afterwards, as files may have gone.
  Future<void> _open(Widget screen) async {
    await Navigator.of(context)
        .push<void>(PortaPageRoute(builder: (_) => screen));
    if (mounted) _look();
  }

  void _list(
    String title,
    List<FileChoice> choices, {
    bool onlyEmpty = false,
    int initial = 0,
  }) => unawaited(
    _open(
      FileListScreen(
        title: title,
        onlyEmpty: onlyEmpty,
        choices: choices,
        initial: initial,
        bin: widget.bin,
        library: widget.library,
        onOpen: widget.onOpen,
        onChanged: widget.onChanged,
        shrink: widget.shrink,
      ),
    ),
  );

  void _openLargest([FileKind? first]) {
    final kinds = [
      null,
      for (final kind in FileKind.values)
        if (widget.data.wholeStorage || kind != FileKind.other) kind,
    ];
    _list('Large files', [
      for (final kind in kinds)
        (kind?.label ?? 'All', () => widget.data.largest(kind)),
    ], initial: kinds.indexOf(first));
  }

  void _openDownloads() => _list('Downloads', [
    ('Biggest', () => widget.data.downloads()),
    ('Oldest', () => widget.data.downloads(oldest: true)),
    ('App installers', () => widget.data.downloads(installers: true)),
  ]);

  void _openScreenshots() => _list('Screenshots and recordings', [
    ('Oldest', () => widget.data.screenshots(oldest: true)),
    ('Biggest', () => widget.data.screenshots()),
  ]);

  void _openEmpty() =>
      _list('Empty files', [('All', widget.data.empty)], onlyEmpty: true);

  Future<void> _openTool(CleanUpTool tool) async {
    final screen = await tool.open();
    if (mounted) await _open(screen);
  }

  void _openIdentical() => unawaited(
    _open(
      IdenticalScreen(
        data: widget.data,
        bin: widget.bin,
        library: widget.library,
        onOpen: widget.onOpen,
        onChanged: widget.onChanged,
      ),
    ),
  );

  Widget _card(_Card card) {
    final gain = card.gain;
    return ListTile(
      leading: Icon(card.icon),
      title: Text(card.title),
      subtitle: Text(
        gain == null
            ? card.subtitle
            : '${gain.files} ${gain.files == 1 ? 'file' : 'files'}',
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 4,
        children: [
          if (gain != null && gain.bytes > 0) Text(sizeLabel(gain.bytes)),
          const Icon(Icons.chevron_right),
        ],
      ),
      onTap: card.onTap,
    );
  }

  /// The cards, once their sizes are known: the biggest first, then those
  /// that have to be opened to tell, then those with nothing in them.
  List<Widget> _cards(List<Gain?> gains) {
    final all = [
      _Card(
        Icons.sd_card_outlined,
        'Large files',
        'The biggest first, of any kind',
        _openLargest,
        gains[0],
      ),
      _Card(
        Icons.download_outlined,
        'Downloads',
        'Old or big files, and app installers',
        _openDownloads,
        gains[1],
      ),
      _Card(
        Icons.screenshot_outlined,
        'Screenshots and recordings',
        'Pictures and videos of the screen',
        _openScreenshots,
        gains[2],
      ),
      _Card(
        Icons.insert_drive_file_outlined,
        'Empty files',
        'Files with nothing in them',
        _openEmpty,
        gains[3],
      ),
      _Card(
        Icons.file_copy_outlined,
        'Identical copies',
        'The same file kept more than once',
        _openIdentical,
        null,
      ),
      for (final (index, tool) in widget.tools.indexed)
        _Card(
          tool.icon,
          tool.title,
          tool.subtitle,
          () => unawaited(_openTool(tool)),
          gains[4 + index],
        ),
    ];
    final sized = [
      for (final card in all)
        if ((card.gain?.files ?? 0) > 0) card,
    ]..sort((a, b) => b.gain!.bytes.compareTo(a.gain!.bytes));
    final empty = [
      for (final card in all)
        if (card.gain?.files == 0) card,
    ];
    return [
      for (final card in sized) _card(card),
      for (final card in all)
        if (card.gain == null) _card(card),
      if (empty.isNotEmpty)
        ExpansionTile(
          leading: const Icon(Icons.check),
          title: Text('Nothing to clear (${empty.length})'),
          children: [for (final card in empty) _card(card)],
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final view = _view;
    final summary = view?.summary;
    final device = widget.data.device;
    final binned = widget.bin.items.length;
    final binSize = binBytes(widget.bin);
    final volumes = [
      for (final volume in summary?.volumes ?? const <VolumeSpace>[])
        if (volume.total > 0) volume,
    ];
    final total = volumes.fold(0, (sum, v) => sum + v.total);
    final used = volumes.fold(0, (sum, v) => sum + v.total - v.free);
    final listed = view?.kinds.values.fold(0, (sum, bytes) => sum + bytes) ?? 0;
    final rest = used - listed - binSize;
    return Scaffold(
      appBar: AppBar(title: const Text('Clean up')),
      body: ListView(
        padding: EdgeInsets.only(bottom: 24 + bottomOverlayClearance(context)),
        children: [
          if (view == null) const LinearProgressIndicator(),
          for (final volume in volumes)
            ListTile(
              leading: const Icon(Icons.storage_outlined),
              title: Text(volume.name),
              subtitle: Text(
                '${sizeLabel(volume.free)} free of ${sizeLabel(volume.total)}',
              ),
            ),
          if (summary != null && (device?.running ?? false))
            const ListTile(
              dense: true,
              title: Text('PORTA is still looking through your files.'),
            ),
          if (view != null && summary == null) ...[
            const ListTile(
              leading: Icon(Icons.info_outline),
              title: Text('Only the files in PORTA\'s libraries are counted.'),
            ),
            if (Platform.isAndroid && device != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: () => unawaited(device.openSettings()),
                    child: const Text('Allow access to all files'),
                  ),
                ),
              ),
          ],
          if (view != null) ...[
            StorageBar(
              bytes: view.kinds,
              total: total,
              rest: rest > 0 ? rest : 0,
              onKind: _openLargest,
            ),
            const Divider(),
            ..._cards(view.gains),
          ],
          ListTile(
            leading: const Icon(Icons.delete_outline),
            title: const Text('Bin'),
            subtitle: Text(
              binned == 0
                  ? 'Empty'
                  : '$binned ${binned == 1 ? 'file' : 'files'} · '
                        '${sizeLabel(binSize)}, still taking space',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => unawaited(openBin(context, widget.bin)),
          ),
        ],
      ),
    );
  }
}

class _Card {
  const _Card(this.icon, this.title, this.subtitle, this.onTap, this.gain);

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  /// Null when only opening the card can tell.
  final Gain? gain;
}

/// The answer of one look, so "no summary" differs from "not asked yet".
class _Looked {
  const _Looked(this.summary, this.kinds, this.gains);

  final DeviceSummary? summary;

  /// Bytes by [FileKind.name].
  final Map<String, int> kinds;

  /// In the order the cards are built, the tools last.
  final List<Gain?> gains;
}
