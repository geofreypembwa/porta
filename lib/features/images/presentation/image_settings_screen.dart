import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../image_services.dart';
import '../../../shared/messages.dart';
import '../../../shared/settings_heading.dart';

class ImageSettingsScreen extends StatelessWidget {
  const ImageSettingsScreen({super.key, this.pickFolder});

  final Future<String?> Function()? pickFolder;

  @override
  Widget build(BuildContext context) {
    final services = ImageScope.of(context);
    final store = services.store;
    return Scaffold(
      appBar: AppBar(title: const Text('Image settings')),
      body: ListenableBuilder(
        listenable: store,
        builder: (context, _) => ListView(
          padding: EdgeInsets.only(
            bottom: 24 + MediaQuery.paddingOf(context).bottom,
          ),
          children: [
            const SettingsHeading('Display'),
            ListTile(
              leading: const Icon(Icons.restart_alt),
              title: const Text('Reset sort and view choices'),
              subtitle: const Text(
                'Every image list returns to its default order and thumbnails.',
              ),
              onTap: () async {
                await store.resetPreferences();
                if (context.mounted) {
                  showMessage(context, 'Image lists reset.');
                }
              },
            ),
            if (pickFolder != null) ...[
              const SettingsHeading('Library'),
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
            const Divider(),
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
