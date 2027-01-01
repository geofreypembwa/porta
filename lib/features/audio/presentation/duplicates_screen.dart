import 'package:material_ui/material_ui.dart';

import '../../../shared/list_notice.dart';
import '../../../shared/dock_insets.dart';
import '../../../shared/porta_page_route.dart';
import '../domain/audio_track.dart';
import '../domain/duplicates.dart';
import 'audio_common.dart';
import 'collection_screens.dart';

Future<void> openDuplicates(BuildContext context) =>
    Navigator.of(context)
        .push<void>(PortaPageRoute(builder: (_) => const DuplicatesScreen()));

/// Lists tracks that are probably the same recording stored more than once.
///
/// This only reports. PORTA never changes or deletes audio on its own: each
/// copy opens the usual track menu, whose actions (Locate in storage, play,
/// details) help the listener decide which copy to keep.
class DuplicatesScreen extends StatelessWidget {
  const DuplicatesScreen({super.key});

  @override
  Widget build(BuildContext context) =>
      libraryBuilder(context, (context, library) {
        final groups = findDuplicateGroups(library.tracks);
        final theme = Theme.of(context);
        return AudioPage(
          title: 'Possible duplicates',
          body: ListView(
            padding: EdgeInsets.fromLTRB(
              16,
              12,
              16,
              24 + bottomOverlayClearance(context),
            ),
            children: [
              Text(
                'Same title and artist, nearly the same length. Nothing is '
                'changed.',
                style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
              ),
              const SizedBox(height: 12),
              if (groups.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 48),
                  child: ListNotice('No duplicates found.'),
                )
              else ...[
                Text(
                  countLabel(groups.length, 'duplicate group'),
                  style: theme.textTheme.labelLarge,
                ),
                const SizedBox(height: 8),
                for (final group in groups) _GroupCard(group: group),
              ],
            ],
          ),
        );
      });
}

class _GroupCard extends StatelessWidget {
  const _GroupCard({required this.group});

  final DuplicateGroup group;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: Semantics(
                header: true,
                child: Text(
                  '${group.title} · ${group.artist}',
                  style: theme.textTheme.titleMedium,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
              child: Text(
                countLabel(group.tracks.length, 'copy', 'copies'),
                style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
              ),
            ),
            for (final track in group.tracks) _CopyTile(track: track),
          ],
        ),
      ),
    );
  }
}

class _CopyTile extends StatelessWidget {
  const _CopyTile({required this.track});

  final AudioTrack track;

  @override
  Widget build(BuildContext context) {
    final where = [
      if (track.volume != null) track.volume!,
      if (track.folder != null) track.folder!,
    ].join(' · ');
    final facts = [
      if (track.format != null) track.format!,
      track.details.sizeLabel,
      if (track.duration case final duration?) durationLabel(duration),
    ].join(' · ');
    return ListTile(
      dense: true,
      leading: const Icon(Icons.audio_file_outlined),
      title: Text(track.filename, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        where.isEmpty ? facts : '$facts\n$where',
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
      ),
      isThreeLine: where.isNotEmpty,
      trailing: IconButton(
        tooltip: 'More options for ${track.filename}',
        icon: const Icon(Icons.more_vert),
        onPressed: () => showTrackActions(context, track),
      ),
      onTap: () => showTrackActions(context, track),
    );
  }
}
