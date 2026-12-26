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
import 'clean_up_data.dart';
import 'identical_screen.dart';
import 'file_list_screen.dart';

int _binBytes(Bin bin) =>
    bin.items.fold(0, (sum, item) => sum + (item.bytes ?? 0));

/// A card that opens a screen another part of PORTA already has.
class CleanUpTool {
  const CleanUpTool({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.open,
  });

  final String title;
  final String subtitle;
  final IconData icon;

  /// Loads what the screen needs, then gives it.
  final Future<Widget> Function() open;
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
  var _asked = 0;

  @override
  void initState() {
    super.initState();
    widget.bin.addListener(_look);
    widget.data.device?.addListener(_look);
    _look();
    // Files added since the last scan would be missing from every list here.
    if (widget.data.wholeStorage) {
      unawaited(widget.data.device!.refreshIfOlder(const Duration(minutes: 1)));
    }
  }

  @override
  void dispose() {
    widget.bin.removeListener(_look);
    widget.data.device?.removeListener(_look);
    super.dispose();
  }

  void _look() => unawaited(_ask());

  Future<void> _ask() async {
    final asked = ++_asked;
    final summary = widget.data.wholeStorage
        ? await widget.data.device!.summary()
        : null;
    // A slower, older answer never replaces a newer one.
    if (mounted && asked == _asked) setState(() => _view = _Looked(summary));
  }

  void _open(Widget screen) => unawaited(
    Navigator.of(context).push<void>(PortaPageRoute(builder: (_) => screen)),
  );

  void _list(
    String title,
    List<FileChoice> choices, {
    bool onlyEmpty = false,
  }) => _open(
    FileListScreen(
      title: title,
      onlyEmpty: onlyEmpty,
      choices: choices,
      bin: widget.bin,
      library: widget.library,
      onOpen: widget.onOpen,
      onChanged: widget.onChanged,
      shrink: widget.shrink,
    ),
  );

  void _openLargest() => _list('Large files', [
    ('All', () => widget.data.largest(null)),
    for (final kind in FileKind.values)
      if (widget.data.wholeStorage || kind != FileKind.other)
        (kind.label, () => widget.data.largest(kind)),
  ]);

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
    if (mounted) _open(screen);
  }

  Widget _card(
    IconData icon,
    String title,
    String subtitle,
    VoidCallback onTap,
  ) => ListTile(
    leading: Icon(icon),
    title: Text(title),
    subtitle: Text(subtitle),
    trailing: const Icon(Icons.chevron_right),
    onTap: onTap,
  );

  void _openIdentical() => _open(
    IdenticalScreen(
      data: widget.data,
      bin: widget.bin,
      library: widget.library,
      onOpen: widget.onOpen,
      onChanged: widget.onChanged,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final summary = _view?.summary;
    final device = widget.data.device;
    final binned = widget.bin.items.length;
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Clean up')),
      body: ListView(
        padding: EdgeInsets.only(bottom: 24 + bottomOverlayClearance(context)),
        children: [
          if (_view == null) const LinearProgressIndicator(),
          if (summary != null) ...[
            for (final volume in summary.volumes)
              if (volume.total > 0)
                ListTile(
                  leading: const Icon(Icons.storage_outlined),
                  title: Text(volume.name),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${sizeLabel(volume.free)} free of '
                        '${sizeLabel(volume.total)}',
                      ),
                      const SizedBox(height: 6),
                      LinearProgressIndicator(
                        value: 1 - volume.free / volume.total,
                        semanticsLabel: '${volume.name} used',
                      ),
                    ],
                  ),
                ),
            if (device?.running ?? false)
              const ListTile(
                dense: true,
                title: Text('PORTA is still looking through your files.'),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
              child: Text('Your files', style: text.titleMedium),
            ),
            for (final kind in FileKind.values)
              ListTile(
                dense: true,
                title: Text(kind.label),
                trailing: Text(sizeLabel(summary.bytes[kind.name] ?? 0)),
              ),
          ] else if (_view != null) ...[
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
          const Divider(),
          _card(
            Icons.file_copy_outlined,
            'Identical copies',
            'The same file kept more than once',
            _openIdentical,
          ),
          _card(
            Icons.sd_card_outlined,
            'Large files',
            'The biggest first, of any kind',
            _openLargest,
          ),
          _card(
            Icons.download_outlined,
            'Downloads',
            'Old or big files, and app installers',
            _openDownloads,
          ),
          _card(
            Icons.screenshot_outlined,
            'Screenshots and recordings',
            'Pictures and videos of the screen',
            _openScreenshots,
          ),
          for (final tool in widget.tools)
            _card(
              tool.icon,
              tool.title,
              tool.subtitle,
              () => unawaited(_openTool(tool)),
            ),
          _card(
            Icons.insert_drive_file_outlined,
            'Empty files',
            'Files with nothing in them',
            _openEmpty,
          ),
          ListTile(
            leading: const Icon(Icons.delete_outline),
            title: const Text('Bin'),
            subtitle: Text(
              binned == 0
                  ? 'Empty'
                  : '$binned ${binned == 1 ? 'file' : 'files'} · '
                        '${sizeLabel(_binBytes(widget.bin))}, '
                        'still taking space',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => unawaited(openBin(context, widget.bin)),
          ),
        ],
      ),
    );
  }
}

/// The answer of one look, so "no summary" differs from "not asked yet".
class _Looked {
  const _Looked(this.summary);

  final DeviceSummary? summary;
}
