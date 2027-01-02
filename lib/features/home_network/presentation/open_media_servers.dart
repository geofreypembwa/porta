import 'package:material_ui/material_ui.dart';

import '../../online/online_feature.dart';
import '../../online/online_services.dart';
import '../../online/presentation/online_settings_screen.dart';
import '../../online/stream_player.dart';
import 'media_servers_screen.dart';

/// Opens the media servers on the home network. While the switch is off it only
/// says so; nothing is searched.
Future<void> openMediaServers(
  BuildContext context, {
  StreamSessionFactory session = EngineStreamSession.new,
}) async {
  final online = OnlineScope.read(context);
  if (online == null) return;
  final navigator = Navigator.of(context);
  if (!online.store.allows(OnlineFeature.homeNetwork)) {
    final settings = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Home network is off'),
        content: const Text(
          'Switch on “Home network” in Online features to find media servers.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Open settings'),
          ),
        ],
      ),
    );
    if (settings == true && navigator.mounted) {
      await navigator.push(
        MaterialPageRoute<void>(builder: (_) => const OnlineSettingsScreen()),
      );
    }
    return;
  }
  await navigator.push(
    MaterialPageRoute<void>(
      builder: (_) => MediaServersScreen(gate: online.home, session: session),
    ),
  );
}
