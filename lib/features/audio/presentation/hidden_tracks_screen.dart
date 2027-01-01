import 'package:material_ui/material_ui.dart';

import '../../../shared/list_notice.dart';
import '../../../shared/dock_insets.dart';
import '../../../shared/porta_page_route.dart';
import '../audio_services.dart';
import '../data/audio_store.dart';
import 'audio_common.dart';
import 'collection_screens.dart';

Future<void> openHiddenTracks(BuildContext context) =>
    Navigator.of(context)
        .push<void>(PortaPageRoute(builder: (_) => const HiddenTracksScreen()));

/// Tracks the listener hid from the Audio library, each with Unhide.
///
/// Hiding only changes PORTA's list, so unhiding never touches a file.
class HiddenTracksScreen extends StatelessWidget {
  const HiddenTracksScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final audio = AudioScope.of(context);
    final store = audio.store;
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final hidden = store.hiddenTracks;
        return AudioPage(
          title: 'Hidden tracks',
          actions: [
            if (hidden.isNotEmpty)
              TextButton(
                onPressed: () async {
                  if (await confirmAudioAction(
                        context,
                        title: 'Unhide all tracks?',
                        message: 'They return to your Audio library. No files are changed.',
                        confirm: 'Unhide all',
                      ) &&
                      context.mounted) {
                    ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
                    await runAudioAction(context, store.unhideAll);
                    await audio.loadedLibrary?.reload();
                  }
                },
                child: const Text('Unhide all'),
              ),
          ],
          body: hidden.isEmpty
              ? const ListNotice('No hidden tracks.')
              : ListView(
                  padding: EdgeInsets.only(
                    bottom: 24 + bottomOverlayClearance(context),
                  ),
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
                      child: Text(
                        '${countLabel(hidden.length, 'hidden track')}. '
                        'They stay on your device and still play from playlists.',
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                    for (final track in hidden) _HiddenTile(track: track),
                  ],
                ),
        );
      },
    );
  }
}

class _HiddenTile extends StatelessWidget {
  const _HiddenTile({required this.track});

  final HiddenTrack track;

  @override
  Widget build(BuildContext context) {
    final audio = AudioScope.of(context);
    final location = track.reference.scheme == 'file'
        ? track.reference.toFilePath()
        : null;
    return ListTile(
      leading: const Icon(Icons.visibility_off_outlined),
      title: Text(track.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: location == null
          ? null
          : Text(location, maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: TextButton(
        onPressed: () async {
          // An earlier "Hidden" Undo no longer applies.
          ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
          await runAudioAction(
            context,
            () => audio.store.unhideTrack(track.reference),
          );
          await audio.loadedLibrary?.reload();
        },
        child: Text('Unhide', semanticsLabel: 'Unhide ${track.name}'),
      ),
    );
  }
}
