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
import 'folders_screen.dart';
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
    final (summary, kinds, chat, gains) = await (
      _try(() async => data.wholeStorage ? data.device!.summary() : null),
      _try(() async => data.wholeStorage ? null : data.kindBytes()),
      _try(data.chatMedia),
      Future.wait([
        of(() => data.largest(null)),
        of(() => data.downloads()),
        of(() => data.screenshots()),
        of(data.empty),
        for (final tool in widget.tools)
          tool.measure == null ? Future.value(null) : _try(tool.measure!),
      ]),
    ).wait;
    return _Looked(
      summary,
      kinds ?? summary?.bytes ?? const {},
      chat ?? const [],
      gains,
    );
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
        card: widget.data.card,
      ),
    ),
  );

  void _openFolders() => unawaited(
    _open(
      FoldersScreen(
        load: widget.data.folders,
        open: (folder) => _open(
          FileListScreen(
            title: folderTitle(folder.path),
            choices: [('All', () => widget.data.folder(folder.path))],
            bin: widget.bin,
            library: widget.library,
            onOpen: widget.onOpen,
            onChanged: widget.onChanged,
            shrink: widget.shrink,
            card: widget.data.card,
          ),
        ),
      ),
    ),
  );

  void _openChat(List<LibraryFile> found) {
    final apps = {
      for (final file in found) ?chatApp(file.reference.toFilePath()),
    }.toList()..sort();
    _list('Chat app media', [
      ('All', widget.data.chatMedia),
      if (apps.length > 1)
        for (final app in apps) (app, () => widget.data.chatMedia(app: app)),
    ]);
  }

  /// Apps' media is only listed once the person asks for it.
  Future<void> _addChatMedia() async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Add chat app media?'),
        content: const Text(
          'Pictures and videos that apps such as WhatsApp keep. Images and '
          'Videos list them too.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Add'),
          ),
        ],
      ),
    );
    if (sure == true) await widget.data.device!.setAppMedia(true);
  }

  void _openLargest([FileKind? first, VolumeSpace? volume]) {
    final kinds = [
      null,
      for (final kind in FileKind.values)
        if (widget.data.wholeStorage || kind != FileKind.other) kind,
    ];
    _list(volume == null ? 'Large files' : 'Large files · ${volume.name}', [
      for (final kind in kinds)
        (
          kind?.label ?? 'All',
          () => widget.data.largest(kind, volume: volume?.id),
        ),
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
  List<Widget> _cards(List<Gain?> gains, List<LibraryFile> chat) {
    // Not yet added: there may be a lot, and nothing says how much.
    final chatAway = chat.isEmpty && !(widget.data.device?.appMedia ?? false);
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
        Icons.folder_outlined,
        'Biggest folders',
        'Where the room goes',
        _openFolders,
        null,
      ),
      if (widget.data.wholeStorage)
        _Card(
          Icons.chat_outlined,
          'Chat app media',
          chatAway ? 'Not added to PORTA yet' : 'Pictures and videos',
          chatAway ? () => unawaited(_addChatMedia()) : () => _openChat(chat),
          chatAway ? null : gainOf(chat),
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
    // Each storage has its own bar when the index can tell them apart.
    final apart =
        volumes.length > 1 && volumes.every((v) => v.bytes.isNotEmpty);
    final total = volumes.fold(0, (sum, v) => sum + v.total);
    final used = volumes.fold(0, (sum, v) => sum + v.total - v.free);
    Widget space(VolumeSpace volume) => ListTile(
      leading: const Icon(Icons.storage_outlined),
      title: Text(volume.name),
      subtitle: Text(
        '${sizeLabel(volume.free)} free of ${sizeLabel(volume.total)}',
      ),
    );
    int over(int used, Map<String, int> listed, int binned) {
      final rest = used - listed.values.fold<int>(0, (a, b) => a + b) - binned;
      return rest > 0 ? rest : 0;
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Clean up')),
      body: ListView(
        padding: EdgeInsets.only(bottom: 24 + bottomOverlayClearance(context)),
        children: [
          if (view == null) const LinearProgressIndicator(),
          if (!apart)
            for (final volume in volumes) space(volume),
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
            if (apart)
              for (final (index, volume) in volumes.indexed) ...[
                space(volume),
                StorageBar(
                  bytes: volume.bytes,
                  total: volume.total,
                  rest: over(
                    volume.total - volume.free,
                    volume.bytes,
                    binBytes(widget.bin, on: volume.id),
                  ),
                  // Android puts the phone's own storage first.
                  restLabel: index == 0 ? 'Apps and system' : 'Not listed',
                  onKind: (kind) => _openLargest(kind, volume),
                ),
              ]
            else
              StorageBar(
                bytes: view.kinds,
                total: total,
                rest: over(used, view.kinds, binSize),
                onKind: _openLargest,
              ),
            const Divider(),
            ..._cards(view.gains, view.chat),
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
  const _Looked(this.summary, this.kinds, this.chat, this.gains);

  final DeviceSummary? summary;

  /// Bytes by [FileKind.name].
  final Map<String, int> kinds;

  /// What chat apps have kept.
  final List<LibraryFile> chat;

  /// In the order the cards are built, the tools last.
  final List<Gain?> gains;
}
