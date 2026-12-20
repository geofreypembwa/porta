import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../shared/dock_insets.dart';
import '../../../shared/porta_page_route.dart';
import '../../files/file_details.dart';
import '../../files/file_operations.dart';
import '../audio_services.dart';
import '../data/audio_store.dart';
import 'audio_common.dart';
import 'collection_screens.dart';
import 'track_file_actions.dart';

Future<void> openBin(BuildContext context) =>
    Navigator.of(context)
        .push<void>(PortaPageRoute(builder: (_) => const BinScreen()));

/// Songs the listener deleted. Each can be restored or removed for good, and
/// PORTA removes them itself after [AudioStore.binKeepDays] days.
class BinScreen extends StatefulWidget {
  const BinScreen({super.key});

  @override
  State<BinScreen> createState() => _BinScreenState();
}

class _BinScreenState extends State<BinScreen> {
  var _purged = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_purged) return;
    _purged = true;
    unawaited(purgeExpiredBin(AudioScope.of(context)));
  }

  Future<void> _restore(AudioServices audio, BinnedTrack item) async {
    try {
      await restoreBinned(audio, item);
      if (mounted) showAudioMessage(context, 'Restored “${item.name}”.');
    } on FileOperationException catch (error) {
      if (mounted) showAudioMessage(context, error.message);
    } on Exception {
      if (mounted) {
        showAudioMessage(context, FileOperationFailure.failed.message);
      }
    }
  }

  Future<void> _removeForGood(
    AudioServices audio,
    List<BinnedTrack> items,
  ) async {
    final single = items.length == 1;
    final sure = await confirmAudioAction(
      context,
      title: single ? 'Delete for good?' : 'Empty the bin?',
      message: single
          ? '“${items.single.name}” will be removed from this device. This '
                'cannot be undone.'
          : '${items.length} songs will be removed from this device. This '
                'cannot be undone.',
      confirm: single ? 'Delete for good' : 'Empty bin',
    );
    if (!sure || !mounted) return;
    try {
      await removeBinnedForGood(audio, items);
      if (mounted) {
        showAudioMessage(
          context,
          single ? 'Deleted for good.' : 'The bin is empty.',
        );
      }
    } on FileOperationException catch (error) {
      if (mounted) showAudioMessage(context, error.message);
    } on Exception {
      if (mounted) {
        showAudioMessage(context, FileOperationFailure.failed.message);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final audio = AudioScope.of(context);
    final colors = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: audio.store,
      builder: (context, _) {
        final items = audio.store.bin;
        return AudioPage(
          title: 'Bin',
          actions: [
            if (items.isNotEmpty)
              TextButton(
                onPressed: () => unawaited(_removeForGood(audio, items)),
                child: const Text('Empty bin'),
              ),
          ],
          body: items.isEmpty
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Text(
                      'The bin is empty. Songs you delete go here first.',
                      textAlign: TextAlign.center,
                    ),
                  ),
                )
              : ListView(
                  padding: EdgeInsets.only(
                    bottom: 24 + bottomOverlayClearance(context),
                  ),
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
                      child: Text(
                        '${countLabel(items.length, 'song')}. PORTA removes '
                        'each one ${AudioStore.binKeepDays} days after you '
                        'deleted it. Until then the files wait in a hidden '
                        'folder on the same storage.',
                        style: TextStyle(color: colors.onSurfaceVariant),
                      ),
                    ),
                    for (final item in items)
                      _BinTile(
                        item: item,
                        onRestore: () => unawaited(_restore(audio, item)),
                        onRemove: () =>
                            unawaited(_removeForGood(audio, [item])),
                      ),
                  ],
                ),
        );
      },
    );
  }
}

class _BinTile extends StatelessWidget {
  const _BinTile({
    required this.item,
    required this.onRestore,
    required this.onRemove,
  });

  final BinnedTrack item;
  final VoidCallback onRestore;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    // Round up: a song deleted a moment ago has the full 30 days left.
    final days = (item.expires.difference(DateTime.now()).inHours / 24)
        .ceil()
        .clamp(0, 999);
    final title = item.title ?? item.name;
    final details = [
      if (item.artist != null) item.artist!,
      if (item.bytes != null)
        FileDetails(name: '', byteLength: item.bytes).sizeLabel,
      days == 0 ? 'Removed today' : 'Removed in ${countLabel(days, 'day')}',
    ].join(' · ');
    return ListTile(
      leading: const Icon(Icons.music_note_outlined),
      title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(details, maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: 'Restore $title',
            icon: const Icon(Icons.restore_from_trash_outlined),
            onPressed: onRestore,
          ),
          IconButton(
            tooltip: 'Delete $title for good',
            icon: Icon(
              Icons.delete_forever_outlined,
              color: Theme.of(context).colorScheme.error,
            ),
            onPressed: onRemove,
          ),
        ],
      ),
    );
  }
}
