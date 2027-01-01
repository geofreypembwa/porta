import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:material_ui/material_ui.dart';

import '../../shared/file_labels.dart';
import '../../shared/messages.dart';
import '../files/file_access.dart';
import '../files/file_details.dart';
import '../files/file_router.dart';
import '../files/viewer_for.dart';
import '../viewers/viewer_chrome.dart';
import 'archive_reader.dart';

/// What is inside an archive, a folder at a time. A tapped entry is written
/// into PORTA's own temporary folder, shown by the usual viewer, and removed
/// when this screen closes. The archive is only read.
class ArchiveScreen extends StatefulWidget {
  const ArchiveScreen({super.key, required this.file, required this.kind});

  final SelectedFile file;
  final ArchiveKind kind;

  @override
  State<ArchiveScreen> createState() => _ArchiveScreenState();
}

class _Folder {
  final folders = <String>{};
  final files = <ArchiveItem>[];
}

class _Opened {
  const _Opened(this.listing, this.tree, this.workspace);

  final ArchiveListing listing;

  /// Each folder by its path, the top one being ''.
  final Map<String, _Folder> tree;

  final String workspace;
}

// Top level, so that what is sent to the other isolate holds no screen.
Future<ArchiveListing> _list(
  String path,
  ArchiveKind kind,
  String workspace,
  String name,
) => _apart(
  kind,
  () => listArchive(path, kind, workspace: workspace, name: name),
);

Future<void> _extract(
  ArchiveListing listing,
  ArchiveItem item,
  String target,
) => _apart(listing.kind, () => extractEntry(listing, item, target));

/// Off the screen's thread. The 7z and RAR decoders are newer than the rest
/// and get a time limit.
Future<T> _apart<T>(ArchiveKind kind, T Function() work) =>
    kind == ArchiveKind.sevenZip || kind == ArchiveKind.rar
    ? runWithin(work, archiveTimeLimit)
    : Isolate.run(work);

Map<String, _Folder> _treeOf(List<ArchiveItem> items) {
  final tree = {'': _Folder()};
  for (final item in items) {
    var path = '';
    final depth = item.folder ? item.parts.length : item.parts.length - 1;
    for (var i = 0; i < depth; i++) {
      final part = item.parts[i];
      tree[path]!.folders.add(part);
      path = path.isEmpty ? part : '$path/$part';
      tree.putIfAbsent(path, _Folder.new);
    }
    if (!item.folder) tree[path]!.files.add(item);
  }
  for (final folder in tree.values) {
    folder.files.sort(
      (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
    );
  }
  return tree;
}

final _ending = RegExp(r'\.[A-Za-z0-9]{1,10}$');

class _ArchiveScreenState extends State<ArchiveScreen> {
  DocumentPathLease? _lease;
  Directory? _workspace;
  late final Future<_Opened> _opened = _open();
  String _folder = '';
  ArchiveItem? _busy;

  Future<_Opened> _open() async {
    final lease = await widget.file.openDocumentPath();
    _lease = lease;
    final workspace = await Directory.systemTemp.createTemp('porta-archive-');
    _workspace = workspace;
    try {
      final listing = await _list(
        lease.path,
        widget.kind,
        workspace.path,
        widget.file.details.name,
      );
      return _Opened(listing, _treeOf(listing.items), workspace.path);
    } finally {
      // Left while it was being read.
      if (!mounted) unawaited(_clear());
    }
  }

  Future<void> _clear() async {
    final workspace = _workspace;
    final lease = _lease;
    _workspace = null;
    _lease = null;
    try {
      await workspace?.delete(recursive: true);
    } on FileSystemException {
      // The system clears its temporary folder in time.
    }
    await lease?.release?.call();
  }

  @override
  void dispose() {
    unawaited(_clear());
    super.dispose();
  }

  Future<void> _openEntry(_Opened opened, ArchiveItem item) async {
    if (_busy != null) return;
    if (item.blocked case final problem?) {
      showMessage(context, problem.message);
      return;
    }
    setState(() => _busy = item);
    try {
      // The name inside the archive gives only the ending.
      final ending = _ending.stringMatch(item.name)?.toLowerCase() ?? '';
      final target =
          '${opened.workspace}/e${opened.listing.items.indexOf(item)}$ending';
      if (!File(target).existsSync()) {
        await _extract(opened.listing, item, target);
      }
      if (!mounted) return;
      final selected = SelectedFile(
        details: FileDetails(name: item.name, byteLength: item.size),
        access: LocalFileAccess(target),
        private: widget.file.private,
      );
      final route = await routeFile(selected);
      if (!mounted) return;
      final viewer = viewerFor(route, selected, () async => null);
      setState(() => _busy = null);
      if (viewer == null) {
        showMessage(context, 'PORTA could not open this entry.');
        return;
      }
      await Navigator.of(context)
          .push(MaterialPageRoute<void>(builder: (_) => viewer));
    } on ArchiveProblemException catch (error) {
      if (mounted) showMessage(context, error.problem.message);
    } on Exception {
      if (mounted) showMessage(context, 'PORTA could not open this entry.');
    } finally {
      if (mounted && _busy != null) setState(() => _busy = null);
    }
  }

  void _up() => setState(() {
    final slash = _folder.lastIndexOf('/');
    _folder = slash < 0 ? '' : _folder.substring(0, slash);
  });

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: _folder.isEmpty,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) _up();
    },
    child: Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.file.details.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            if (_folder.isNotEmpty)
              Text(
                _folder,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
          ],
        ),
      ),
      body: SafeArea(
        child: FutureBuilder<_Opened>(
          future: _opened,
          builder: (context, snapshot) {
            if (snapshot.error case final error?) {
              return ViewerStatus.error(switch (error) {
                ArchiveProblemException() => error.problem.message,
                FileReadException(failure: FileReadFailure.tooLarge) => 'An archive handed over by another app can be 256 MB at most.',
                _ => 'PORTA could not read this file.',
              });
            }
            final opened = snapshot.data;
            if (opened == null) {
              return const ViewerStatus.loading('Reading the archive…');
            }
            return _contents(context, opened);
          },
        ),
      ),
    ),
  );

  Widget _contents(BuildContext context, _Opened opened) {
    final folder = opened.tree[_folder]!;
    final folders = folder.folders.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    final listing = opened.listing;
    final count = listing.items.where((item) => !item.folder).length;
    final about = [
      '${listing.kind.label} · $count ${count == 1 ? 'file' : 'files'}',
      if (listing.cut) 'Only the first entries are listed.',
    ].join(' · ');
    return ListView.builder(
      itemCount: 1 + folders.length + folder.files.length,
      itemBuilder: (context, index) {
        if (index == 0) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Text(
              count == 0 && folders.isEmpty ? '$about\nIt is empty.' : about,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          );
        }
        if (index <= folders.length) {
          final name = folders[index - 1];
          return ListTile(
            leading: const Icon(Icons.folder_outlined),
            title: Text(name, maxLines: 2, overflow: TextOverflow.ellipsis),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => setState(
              () => _folder = _folder.isEmpty ? name : '$_folder/$name',
            ),
          );
        }
        final item = folder.files[index - 1 - folders.length];
        return ListTile(
          leading: Icon(switch (item.blocked) {
            ArchiveProblem.encrypted => Icons.lock_outline,
            null => Icons.insert_drive_file_outlined,
            _ => Icons.block,
          }),
          title: Text(item.name, maxLines: 2, overflow: TextOverflow.ellipsis),
          subtitle: Text(sizeLabel(item.size)),
          trailing: identical(_busy, item)
              ? const SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : null,
          onTap: () => unawaited(_openEntry(opened, item)),
        );
      },
    );
  }
}
