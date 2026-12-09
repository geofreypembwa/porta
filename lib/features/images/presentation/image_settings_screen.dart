import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../image_services.dart';

class ImageSettingsScreen extends StatelessWidget {
  const ImageSettingsScreen({
    super.key,
    this.onDeviceSettings,
    this.pickFolder,
  });

  final VoidCallback? onDeviceSettings;
  final Future<String?> Function()? pickFolder;

  @override
  Widget build(BuildContext context) {
    final services = ImageScope.of(context);
    final store = services.store;
    return Scaffold(
      appBar: AppBar(title: const Text('Images settings')),
      body: ListenableBuilder(
        listenable: store,
        builder: (context, _) => ListView(
          padding: EdgeInsets.only(
            bottom: 24 + MediaQuery.paddingOf(context).bottom,
          ),
          children: [
            if (onDeviceSettings != null)
              ListTile(
                leading: const Icon(Icons.folder_open_outlined),
                title: const Text('Library & storage'),
                subtitle: const Text(
                  'Allow shared storage access, scan and exclude folders.',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: onDeviceSettings,
              ),
            if (pickFolder != null) ...[
              const _SectionLabel('Picture folders'),
              for (final folder in store.folders)
                ListTile(
                  leading: const Icon(Icons.folder_outlined),
                  title: Text(folder, maxLines: 2),
                  trailing: IconButton(
                    tooltip: 'Remove folder',
                    icon: const Icon(Icons.close),
                    onPressed: () async {
                      await store.removeFolder(folder);
                      unawaited(services.loadedLibrary?.reload());
                    },
                  ),
                ),
              ListTile(
                leading: const Icon(Icons.create_new_folder_outlined),
                title: const Text('Add a folder'),
                onTap: () async {
                  final folder = await pickFolder!();
                  if (folder == null) return;
                  await store.addFolder(folder);
                  unawaited(services.loadedLibrary?.reload());
                },
              ),
            ],
            const _SectionLabel('Viewing'),
            ListTile(
              leading: const Icon(Icons.restart_alt),
              title: const Text('Reset sort and view choices'),
              subtitle: const Text(
                'Every image list returns to its default order and thumbnails.',
              ),
              onTap: () async {
                await store.resetPreferences();
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Image lists reset.')),
                  );
                }
              },
            ),
            const ListTile(
              leading: Icon(Icons.shield_outlined),
              title: Text('Your pictures stay unchanged'),
              subtitle: Text(
                'Rotating an image only changes how it is shown. PORTA never edits or uploads your pictures.',
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
    child: Text(text, style: Theme.of(context).textTheme.titleSmall),
  );
}
