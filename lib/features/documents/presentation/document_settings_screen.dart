import 'package:material_ui/material_ui.dart';

import '../../settings/privacy_screen.dart';
import '../data/document_library.dart';
import '../data/document_store.dart';
import '../document_services.dart';
import '../domain/document_format.dart';
import '../../../shared/messages.dart';
import '../../../shared/settings_heading.dart';

/// Document settings. Every option changes real behavior.
class DocumentSettingsScreen extends StatelessWidget {
  const DocumentSettingsScreen({super.key, this.pickFolder});

  final Future<String?> Function()? pickFolder;

  @override
  Widget build(BuildContext context) {
    final services = DocumentScope.of(context);
    final store = services.store;
    final library = services.loadedLibrary;
    return Scaffold(
      appBar: AppBar(title: const Text('Document settings')),
      body: ListenableBuilder(
        listenable: Listenable.merge([store, ?library]),
        builder: (context, _) => ListView(
          padding: EdgeInsets.only(
            bottom: 32 + MediaQuery.paddingOf(context).bottom,
          ),
          children: [
            const SettingsHeading('Reading'),
            ListTile(
              title: const Text('When a document has a saved position'),
              subtitle: Text(store.resume.label),
              onTap: () => _chooseResume(context, store),
            ),
            SwitchListTile(
              title: const Text('Keep screen on'),
              subtitle: const Text(
                'The screen does not sleep while a document is open.',
              ),
              value: store.keepScreenOn,
              onChanged: store.setKeepScreenOn,
            ),
            const Divider(),
            const SettingsHeading('Display'),
            SwitchListTile(
              title: const Text('Show Continue reading on Documents'),
              subtitle: const Text(
                'Above your documents. Home is set in Continue settings.',
              ),
              value: store.resumeCard,
              onChanged: (value) =>
                  _run(context, () => store.setResumeCard(value)),
            ),
            SwitchListTile(
              title: const Text('Show previews'),
              subtitle: const Text(
                'A picture of the first page, cells or lines of each document '
                'in lists. Drawn on this device and never saved or sent.',
              ),
              value: store.previews,
              onChanged: (value) =>
                  _run(context, () => store.setPreviews(value)),
            ),
            const Divider(),
            const SettingsHeading('Library'),
            if (library != null)
              ListTile(
                leading: const Icon(Icons.refresh),
                title: const Text('Refresh library'),
                subtitle: Text(
                  library.loading
                      ? 'Refreshing…'
                      : '${library.items.length} documents known',
                ),
                onTap: library.loading
                    ? null
                    : () async {
                        // New files on the device when PORTA may read it,
                        // otherwise PORTA's own index is re-read.
                        if (await library.device?.rescan() ?? false) return;
                        await library.reload();
                      },
              ),
            if (library?.source == DocumentLibrarySource.documentFolders) ...[
              for (final folder in store.folders)
                ListTile(
                  leading: const Icon(Icons.folder_outlined),
                  title: Text(folder),
                  trailing: IconButton(
                    tooltip: 'Remove folder from Documents',
                    onPressed: () async {
                      await _run(context, () => store.removeFolder(folder));
                      await library?.reload();
                    },
                    icon: const Icon(Icons.remove_circle_outline),
                  ),
                ),
              if (pickFolder != null)
                ListTile(
                  leading: const Icon(Icons.create_new_folder_outlined),
                  title: const Text('Add a folder'),
                  subtitle: const Text('Files stay where they are.'),
                  onTap: () async {
                    final folder = await pickFolder!();
                    if (folder == null || !context.mounted) return;
                    await _run(context, () => store.addFolder(folder));
                    await library?.reload();
                  },
                ),
            ],
            const Divider(),
            const SettingsHeading('History'),
            SwitchListTile(
              title: const Text('Remember reading history'),
              subtitle: const Text(
                'Recently opened in Documents. Separate from PORTA Recent.',
              ),
              value: store.rememberHistory,
              onChanged: (value) =>
                  _run(context, () => store.setRememberHistory(value)),
            ),
            SwitchListTile(
              title: const Text('Save reading positions'),
              subtitle: const Text(
                'Pages, lines and sheets, stored only on this device.',
              ),
              value: store.savePositions,
              onChanged: (value) =>
                  _run(context, () => store.setSavePositions(value)),
            ),
            const ClearHistoryTile(HistoryKind.documents),
            const Divider(),
            const SettingsHeading('What PORTA can show'),
            for (final family in DocumentFamily.values)
              ExpansionTile(
                leading: Icon(family.icon),
                title: Text(family.label),
                children: [
                  for (final MapEntry(key: extension, value: format)
                      in documentFormats.entries)
                    if (format.family == family)
                      ListTile(
                        dense: true,
                        title: Text('.$extension · ${format.label}'),
                        subtitle: Text(format.tier.label),
                      ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _run(
    BuildContext context,
    Future<void> Function() action,
  ) async {
    try {
      await action();
    } on Exception {
      if (context.mounted) {
        showMessage(context, 'The setting could not be saved.');
      }
    }
  }

  Future<void> _chooseResume(BuildContext context, DocumentStore store) async {
    final chosen = await showDialog<ResumeMode>(
      context: context,
      builder: (dialog) => SimpleDialog(
        title: const Text('When a document has a saved position'),
        children: [
          for (final mode in ResumeMode.values)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(dialog, mode),
              child: Row(
                children: [
                  Icon(
                    mode == store.resume
                        ? Icons.radio_button_checked
                        : Icons.radio_button_off,
                  ),
                  const SizedBox(width: 12),
                  Expanded(child: Text(mode.label)),
                ],
              ),
            ),
        ],
      ),
    );
    if (chosen != null && context.mounted) {
      await _run(context, () => store.setResume(chosen));
    }
  }
}
