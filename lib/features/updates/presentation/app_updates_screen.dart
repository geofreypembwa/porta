import 'package:material_ui/material_ui.dart';

import '../../../shared/messages.dart';
import '../../online/online_services.dart';
import 'update_controls.dart';

/// Settings → About → App updates. The master switch is here too, because the
/// update switches wait for it; nothing changes until the person taps.
class AppUpdatesScreen extends StatelessWidget {
  const AppUpdatesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final store = OnlineScope.of(context).store;
    return Scaffold(
      appBar: AppBar(title: const Text('App updates')),
      body: ListView(
        padding: EdgeInsets.only(
          bottom: 24 + MediaQuery.paddingOf(context).bottom,
        ),
        children: [
          ListenableBuilder(
            listenable: store,
            builder: (context, _) => SwitchListTile(
              key: const Key('online-master'),
              secondary: const Icon(Icons.public),
              title: const Text('Allow online features'),
              value: store.enabled,
              onChanged: (value) async {
                try {
                  await store.setEnabled(value);
                } on Exception {
                  if (context.mounted) {
                    showMessage(
                      context,
                      'Couldn’t save this setting. Try again.',
                    );
                  }
                }
              },
            ),
          ),
          const UpdateControls(),
        ],
      ),
    );
  }
}
