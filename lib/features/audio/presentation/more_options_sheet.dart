import 'dart:async';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../../app/porta_theme.dart';
import '../audio_services.dart';
import '../../files/file_sharing.dart' show canShareFiles;
import '../../haven/haven_scope.dart';
import '../data/track_files.dart';
import '../domain/audio_track.dart';
import 'audio_common.dart';
import 'now_playing_sheets.dart';
import 'track_details_editor.dart';
import 'track_file_actions.dart';

/// Frosted 3-dot options sheet (Lark-style): track header plus grouped rows.
class MoreOptionsSheet extends StatelessWidget {
  const MoreOptionsSheet({
    super.key,
    required this.audio,
    required this.track,
    required this.onClose,
    required this.host,
  });

  final AudioServices audio;
  final AudioTrack track;
  final VoidCallback onClose;

  /// The screen that opened this sheet. It outlives the sheet, so actions that
  /// ask a question first (rename, delete, copy, move) can still finish.
  final BuildContext host;

  Widget _row(
    BuildContext context,
    IconData icon,
    String label, {
    VoidCallback? onTap,
    Color? color,
    Key? key,
  }) => ListTile(
    key: key,
    leading: Icon(icon, color: color),
    title: Text(label, style: TextStyle(color: color)),
    onTap: () {
      onClose();
      onTap?.call();
    },
  );

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final palette = PortaPalette.of(context);
    return ClipRRect(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: Material(
          color: colors.surface.withValues(alpha: 0.72),
          child: Container(
            padding: const EdgeInsets.only(bottom: 12),
            child: SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(height: 8),
                  Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: palette.muted.withValues(alpha: 0.4),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 44,
                          height: 44,
                          child: AudioArtwork(track: track, size: 44),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                track.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              Text(
                                track.tags.artist ?? '',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13,
                                  color: palette.muted,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: 'Edit track details',
                          icon: const Icon(Icons.edit_outlined),
                          onPressed: () {
                            onClose();
                            unawaited(editTrackDetails(host, track));
                          },
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 24),
                  Flexible(
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _row(
                            context,
                            Icons.bookmarks_outlined,
                            'Bookmarks',
                            onTap: () =>
                                unawaited(showBookmarksSheet(host, track)),
                          ),
                          _row(
                            context,
                            Icons.more_time,
                            'Jump to time',
                            onTap: () => unawaited(showJumpToTimeSheet(host)),
                          ),
                          _row(
                            context,
                            Icons.repeat_on,
                            audio.controller.looping
                                ? 'A–B repeat (on)'
                                : audio.controller.loopA != null
                                ? 'A–B repeat (set the end)'
                                : 'A–B repeat',
                            onTap: () => unawaited(showLoopSheet(host)),
                          ),
                          _row(
                            context,
                            Icons.speed,
                            'Playback speed',
                            onTap: () => unawaited(showSpeedSheet(host)),
                          ),
                          _row(
                            context,
                            Icons.bedtime_outlined,
                            'Sleep timer',
                            onTap: () => unawaited(showSleepTimerSheet(host)),
                          ),
                          _row(
                            context,
                            Icons.info_outline,
                            'File information',
                            onTap: () => unawaited(showTrackInfo(host, track)),
                          ),
                          if (canFavorite(track))
                            _row(
                              context,
                              Icons.playlist_add,
                              'Add to playlist',
                              onTap: () =>
                                  unawaited(addToPlaylist(host, [track])),
                            ),
                          if (canShareFiles) ...[
                            _row(
                              context,
                              Icons.share_outlined,
                              'Share',
                              onTap: () => unawaited(shareTrack(host, track)),
                            ),
                            _row(
                              context,
                              Icons.short_text,
                              'Share track info',
                              key: const ValueKey('share-info'),
                              onTap: () =>
                                  unawaited(shareTrackInfo(host, track)),
                            ),
                            _row(
                              context,
                              Icons.open_in_new,
                              'Open with…',
                              onTap: () =>
                                  unawaited(openTrackWith(host, track)),
                            ),
                          ],
                          if (TrackFiles.canChange(track) &&
                              audio.loadedLibrary != null) ...[
                            _row(
                              context,
                              Icons.file_copy_outlined,
                              'Copy to…',
                              key: const ValueKey('copy-to'),
                              onTap: () => unawaited(
                                copyOrMoveTrackDialog(host, track, move: false),
                              ),
                            ),
                            _row(
                              context,
                              Icons.drive_file_move_outlined,
                              'Move to…',
                              key: const ValueKey('move-to'),
                              onTap: () => unawaited(
                                copyOrMoveTrackDialog(host, track, move: true),
                              ),
                            ),
                            if (HavenScope.read(host) != null)
                              _row(
                                context,
                                Icons.lock_outline,
                                'Move to Haven',
                                onTap: () =>
                                    unawaited(moveTracksToHaven(host, [track])),
                              ),
                            _row(
                              context,
                              Icons.drive_file_rename_outline,
                              'Rename file',
                              onTap: () =>
                                  unawaited(renameTrackDialog(host, track)),
                            ),
                            _row(
                              context,
                              Icons.delete_outline,
                              'Delete…',
                              color: colors.error,
                              onTap: () =>
                                  unawaited(deleteTrackFiles(host, [track])),
                            ),
                          ],
                          const Divider(height: 24),
                          _row(
                            context,
                            Icons.stop_circle_outlined,
                            'Stop and close player',
                            color: colors.error,
                            onTap: () async {
                              await audio.controller.stop();
                              if (context.mounted) Navigator.maybePop(context);
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
