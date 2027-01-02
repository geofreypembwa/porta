import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../shared/dock_insets.dart';
import '../../shared/file_labels.dart';
import '../../shared/list_notice.dart';
import '../device_library/device_library.dart';

/// The folders taking the most room. A folder opens as a list of its files.
class FoldersScreen extends StatefulWidget {
  const FoldersScreen({super.key, required this.load, required this.open});

  final Future<List<FolderUse>> Function() load;

  /// Shows the folder's files, and returns once the person is done there.
  final Future<void> Function(FolderUse folder) open;

  @override
  State<FoldersScreen> createState() => _FoldersScreenState();
}

class _FoldersScreenState extends State<FoldersScreen> {
  List<FolderUse>? _folders;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final folders = await widget.load();
    if (mounted) setState(() => _folders = folders);
  }

  Future<void> _open(FolderUse folder) async {
    await widget.open(folder);
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final folders = _folders;
    return Scaffold(
      appBar: AppBar(title: const Text('Biggest folders')),
      body: folders == null
          ? const Center(child: CircularProgressIndicator())
          : folders.isEmpty
          ? const ListNotice('No folders found.')
          : ListView.builder(
              padding: EdgeInsets.only(
                bottom: 24 + bottomOverlayClearance(context),
              ),
              itemCount: folders.length,
              itemBuilder: (context, index) {
                final folder = folders[index];
                return ListTile(
                  leading: const Icon(Icons.folder_outlined),
                  title: Text(
                    folderTitle(folder.path),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    '${folder.files} ${folder.files == 1 ? 'file' : 'files'}'
                    ' · ${folder.path}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: Text(sizeLabel(folder.bytes)),
                  onTap: () => unawaited(_open(folder)),
                );
              },
            ),
    );
  }
}
