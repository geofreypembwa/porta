import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../../shared/highlighted_text.dart';
import '../../../shared/porta_page_route.dart';
import '../../../shared/text_prompt_dialog.dart';

import '../../files/file_sharing.dart' show canShareFiles;
import '../../haven/haven_scope.dart';
import '../../library/local_library.dart';
import '../../media/media_format.dart' show playbackTime;
import '../audio_services.dart';
import '../data/audio_store.dart';
import '../data/track_files.dart';
import '../domain/audio_track.dart';
import '../playback/audio_controller.dart';
import 'track_details_editor.dart';
import 'track_file_actions.dart';
import 'now_playing_screen.dart' show LyricsScreen, pickAndSaveOfflineLyrics;
import 'audio_workspace.dart' show locateInExplore;

/// Short, human-readable duration such as "3:07" or "1:02:45".
String durationLabel(Duration? duration) =>
    duration == null ? '' : playbackTime(duration);

/// A longer description such as "1 h 5 min" for album and playlist totals.
String totalLabel(Duration? duration) {
  if (duration == null) return '';
  final hours = duration.inHours;
  final minutes = duration.inMinutes.remainder(60);
  if (hours == 0) return '${duration.inMinutes} min';
  return minutes == 0 ? '$hours h' : '$hours h $minutes min';
}

String countLabel(int count, String singular, [String? plural]) =>
    '$count ${count == 1 ? singular : plural ?? '${singular}s'}';

void showAudioMessage(BuildContext context, String message) {
  ScaffoldMessenger.maybeOf(context)
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

/// Runs a store or library change and reports failures in a snack bar.
Future<bool> runAudioAction(
  BuildContext context,
  Future<void> Function() action, {
  String? success,
}) async {
  try {
    await action();
    if (success != null && context.mounted) showAudioMessage(context, success);
    return true;
  } on AudioStoreLimit catch (error) {
    if (context.mounted) showAudioMessage(context, error.message);
  } on AudioStoreFailure catch (error) {
    if (context.mounted) showAudioMessage(context, error.message);
  } on LibraryLimit {
    if (context.mounted) {
      showAudioMessage(
        context,
        'Favorites is full. Remove some favorites first.',
      );
    }
  } on LibraryFailure catch (error) {
    if (context.mounted) showAudioMessage(context, error.message);
  }
  return false;
}

/// Hides [track] from the Audio library, with an Undo. Only PORTA's list
/// changes: the file is not touched and it still plays from a playlist.
Future<void> hideFromLibrary(BuildContext context, AudioTrack track) async {
  final audio = AudioScope.of(context);
  final library = audio.loadedLibrary;
  final hidden = await runAudioAction(
    context,
    () => audio.store.hideTrack(track.libraryFile),
  );
  if (!hidden) return;
  await library?.reload();
  if (!context.mounted) return;
  ScaffoldMessenger.maybeOf(context)
    ?..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: const Text('Hidden from your library.'),
        persist: false,
        duration: const Duration(seconds: 6),
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () async {
            await audio.store.unhideTrack(track.reference);
            await library?.reload();
          },
        ),
      ),
    );
}

Future<bool> confirmAudioAction(
  BuildContext context, {
  required String title,
  required String message,
  required String confirm,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(confirm),
          ),
        ],
      ),
    ) ==
    true;

/// Asks for text in a dialog. See [showTextPrompt] for why the dialog owns
/// its controller.
Future<String?> askForText(
  BuildContext context, {
  required String title,
  required String label,
  required String action,
  String initial = '',
  int maxLength = 80,
  int maxLines = 1,
}) => showTextPrompt(
  context,
  title: title,
  label: label,
  action: action,
  initial: initial,
  maxLength: maxLength,
  maxLines: maxLines,
);

// Favorites ----------------------------------------------------------------

/// Audio Favorites are PORTA's shared Favorites, filtered to audio.
bool isFavorite(AudioServices audio, AudioTrack track) =>
    audio.localLibrary?.isFavorite(track.libraryFile) ?? false;

bool canFavorite(AudioTrack track) =>
    track.reference.scheme == 'file' || track.reference.scheme == 'content';

Future<void> setFavorite(
  BuildContext context,
  List<AudioTrack> tracks, {
  required bool favorite,
}) async {
  final library = AudioScope.of(context).localLibrary;
  final files = [
    for (final track in tracks)
      if (canFavorite(track)) track.libraryFile,
  ];
  if (library == null || files.isEmpty) return;
  await runAudioAction(
    context,
    () => library.setMembership(files, include: favorite),
    success: favorite ? 'Added to Favorites.' : 'Removed from Favorites.',
  );
}

// Playlists ----------------------------------------------------------------

/// Asks which playlist to add [tracks] to, offering a new one.
Future<void> addToPlaylist(
  BuildContext context,
  List<AudioTrack> tracks,
) async {
  final store = AudioScope.of(context).store;
  final files = [
    for (final track in tracks)
      if (canFavorite(track)) track.libraryFile,
  ];
  if (files.isEmpty) {
    showAudioMessage(
      context,
      'Files opened only for this session can’t be added to playlists.',
    );
    return;
  }
  const create = '\u0000new';
  final choice = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheet) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(sheet).height * 0.7,
        ),
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              title: Text(
                'Add ${countLabel(files.length, 'track')} to a playlist',
                style: Theme.of(sheet).textTheme.titleMedium,
              ),
            ),
            ListTile(
              leading: const Icon(Icons.add),
              title: const Text('New playlist'),
              onTap: () => Navigator.pop(sheet, create),
            ),
            for (final playlist in store.playlists)
              ListTile(
                leading: const Icon(Icons.queue_music_outlined),
                title: Text(playlist.name),
                subtitle: Text(countLabel(playlist.entries.length, 'track')),
                onTap: () => Navigator.pop(sheet, playlist.id),
              ),
          ],
        ),
      ),
    ),
  );
  if (choice == null || !context.mounted) return;
  if (choice == create) {
    final name = await askForText(
      context,
      title: 'New playlist',
      label: 'Playlist name',
      action: 'Create',
    );
    if (name == null || !context.mounted) return;
    await runAudioAction(
      context,
      () => store.createPlaylist(name, files: files),
      success: 'Playlist created.',
    );
    return;
  }
  await runAudioAction(
    context,
    () => store.addToPlaylist(choice, files),
    success: 'Added to playlist.',
  );
}

// Artwork ------------------------------------------------------------------

/// Embedded album artwork, or a consistent PORTA placeholder.
///
/// Covers are decoded at the size they are shown, so large embedded images
/// do not occupy full-resolution memory.
class AudioArtwork extends StatefulWidget {
  const AudioArtwork({
    super.key,
    required this.track,
    this.size = 48,
    this.radius = 10,
    this.albumKey,
    this.decodeScale = 1,
  });

  final AudioTrack? track;

  /// How much larger than [size] the picture will be shown (full-bleed
  /// artwork), so it is decoded sharply enough. A picture is never decoded
  /// larger than it is.
  final double decodeScale;

  /// When set, a cover the listener chose for this album replaces the
  /// embedded one.
  final String? albumKey;
  final double size;
  final double radius;

  @override
  State<AudioArtwork> createState() => _AudioArtworkState();
}

class _AudioArtworkState extends State<AudioArtwork> {
  Future<Uint8List?>? _bytes;
  Uri? _for;
  bool _chosen = false;

  void _load() {
    final track = widget.track;
    final audio = AudioScope.maybeOf(context);
    final key = widget.albumKey;
    final chosen = key != null && (audio?.store.hasAlbumCover(key) ?? false);
    if (track?.reference == _for && _chosen == chosen && _bytes != null) {
      return;
    }
    _for = track?.reference;
    _chosen = chosen;
    if (chosen) {
      _bytes = audio!.store.albumCover(key);
    } else {
      _bytes = track == null || audio == null ? null : audio.artworkFor(track);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _load();
  }

  @override
  void didUpdateWidget(AudioArtwork oldWidget) {
    super.didUpdateWidget(oldWidget);
    final chosen =
        widget.albumKey != null &&
        (AudioScope.maybeOf(context)?.store.hasAlbumCover(widget.albumKey!) ??
            false);
    if (oldWidget.track?.reference != widget.track?.reference ||
        oldWidget.track?.tags.hasArtwork != widget.track?.tags.hasArtwork ||
        oldWidget.albumKey != widget.albumKey ||
        chosen != _chosen) {
      _bytes = null;
      _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final placeholder = DecoratedBox(
      decoration: BoxDecoration(
        color: colors.primaryContainer,
        borderRadius: BorderRadius.circular(widget.radius),
      ),
      child: Center(
        child: Icon(
          widget.track?.isVideo == true
              ? Icons.movie_outlined
              : Icons.music_note_rounded,
          size: widget.size * 0.45,
          color: colors.onPrimaryContainer,
        ),
      ),
    );
    final pixels =
        (widget.size *
                widget.decodeScale *
                MediaQuery.devicePixelRatioOf(context))
            .round();
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: widget.size,
        child: _bytes == null
            ? placeholder
            : FutureBuilder<Uint8List?>(
                key: ValueKey((widget.track?.reference, _chosen, _bytes)),
                future: _bytes,
                builder: (context, snapshot) {
                  final bytes = snapshot.data;
                  if (bytes == null) return placeholder;
                  return ClipRRect(
                    borderRadius: BorderRadius.circular(widget.radius),
                    child: Image(
                      image: ResizeImage(
                        MemoryImage(bytes),
                        width: pixels,
                        policy: ResizeImagePolicy.fit,
                      ),
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                      errorBuilder: (_, _, _) => placeholder,
                    ),
                  );
                },
              ),
      ),
    );
  }
}

// Music video and lyrics badges ---------------------------------------------

class MusicVideoBadge extends StatelessWidget {
  const MusicVideoBadge({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return _SmallBadge(
      icon: Icons.movie_outlined,
      label: 'MV',
      background: colors.secondaryContainer,
      foreground: colors.onSecondaryContainer,
    );
  }
}

class LyricsBadge extends StatelessWidget {
  const LyricsBadge({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return _SmallBadge(
      icon: Icons.lyrics_outlined,
      label: 'LYRICS',
      background: colors.tertiaryContainer,
      foreground: colors.onTertiaryContainer,
    );
  }
}

class _SmallBadge extends StatelessWidget {
  const _SmallBadge({
    required this.icon,
    required this.label,
    required this.background,
    required this.foreground,
  });

  final IconData icon;
  final String label;
  final Color background;
  final Color foreground;

  @override
  Widget build(BuildContext context) => Semantics(
    label: label == 'MV' ? 'Music video' : 'Lyrics available',
    excludeSemantics: true,
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 11, color: foreground),
            const SizedBox(width: 2),
            Text(
              label,
              style: TextStyle(
                fontSize: 9,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.2,
                color: foreground,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

// Track rows ---------------------------------------------------------------

enum TrackRowStyle {
  /// Title, artist and album, for listening views.
  music,

  /// Filename, extension, size and date, for Explore.
  file,
}

class TrackTile extends StatelessWidget {
  const TrackTile({
    super.key,
    required this.track,
    required this.onTap,
    this.onLongPress,
    this.onMenu,
    this.selected,
    this.style = TrackRowStyle.music,
    this.leadingNumber,
    this.unavailable = false,
    this.showAlbum = true,
    this.detail,
    this.dense = false,
    this.highlight = const [],
  });

  final AudioTrack track;

  /// Lower-case search words to mark in the title and the second line.
  final List<String> highlight;

  /// Shown first in the second line, such as "24 plays".
  final String? detail;

  /// Compact list density.
  final bool dense;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onMenu;

  /// Null outside selection mode.
  final bool? selected;
  final TrackRowStyle style;
  final int? leadingNumber;
  final bool unavailable;
  final bool showAlbum;

  @override
  Widget build(BuildContext context) {
    final audio = AudioScope.of(context);
    final colors = Theme.of(context).colorScheme;
    final favorite = isFavorite(audio, track);
    return ValueListenableBuilder<NowPlaying>(
      valueListenable: audio.controller.current,
      builder: (context, now, _) {
        final current = now.reference == track.reference;
        final file = style == TrackRowStyle.file;
        final subtitle = file
            ? [
                track.format ?? 'Audio',
                track.details.sizeLabel,
                if (track.modified case final date?) _date(date),
              ].join(' · ')
            : [
                ?detail,
                track.artist,
                if (showAlbum && track.tags.album != null) track.album,
              ].join(' · ');
        final selection = selected;
        final Widget leading;
        if (selection != null) {
          leading = Checkbox(value: selection, onChanged: (_) => onTap());
        } else if (leadingNumber case final number?) {
          leading = SizedBox(
            width: 32,
            child: Text(
              '$number',
              textAlign: TextAlign.center,
              style: TextStyle(color: colors.onSurfaceVariant),
            ),
          );
        } else {
          leading = AudioArtwork(track: track, size: 44);
        }
        return Semantics(
          selected: current,
          label: current ? (now.playing ? 'Playing' : 'Paused') : null,
          child: ListTile(
            contentPadding: const EdgeInsetsDirectional.only(start: 12, end: 4),
            visualDensity: dense ? VisualDensity.compact : null,
            selected: current || (selection ?? false),
            selectedTileColor: current
                ? colors.primaryContainer.withValues(alpha: 0.35)
                : null,
            leading: leading,
            title: HighlightedText(
              file ? track.filename : track.title,
              terms: highlight,
              style: unavailable
                  ? TextStyle(color: colors.onSurfaceVariant)
                  : null,
            ),
            subtitle: HighlightedText(
              unavailable ? 'Unavailable · $subtitle' : subtitle,
              terms: highlight,
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                // The playing and paused indicators are state, not a
                // measured audio visualization.
                if (current)
                  Icon(
                    now.playing ? Icons.graphic_eq : Icons.pause_rounded,
                    size: 18,
                    color: colors.primary,
                  ),
                if (favorite)
                  Padding(
                    padding: const EdgeInsets.only(left: 4),
                    child: Icon(
                      Icons.star_rounded,
                      size: 18,
                      color: colors.primary,
                      semanticLabel: 'Favorite',
                    ),
                  ),
                if (track.isVideo)
                  const Padding(
                    padding: EdgeInsets.only(left: 6),
                    child: MusicVideoBadge(),
                  ),
                if (track.duration case final duration?)
                  Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: Text(
                      durationLabel(duration),
                      style: TextStyle(color: colors.onSurfaceVariant),
                    ),
                  ),
                if (onMenu != null && selection == null)
                  IconButton(
                    tooltip: 'More options for ${track.title}',
                    icon: const Icon(Icons.more_vert),
                    onPressed: onMenu,
                  )
                else
                  const SizedBox(width: 12),
              ],
            ),
            onTap: onTap,
            onLongPress: onLongPress,
          ),
        );
      },
    );
  }
}

String _date(DateTime date) =>
    '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

String dateLabel(DateTime date) => _date(date);

// Track actions --------------------------------------------------------------

class TrackAction {
  const TrackAction(this.icon, this.label, this.onSelected);

  final IconData icon;
  final String label;
  final VoidCallback onSelected;
}

/// The overflow menu shared by every track list.
Future<void> showTrackActions(
  BuildContext context,
  AudioTrack track, {
  List<TrackAction> extra = const [],
  void Function(AudioTrack track)? onShowInfo,
  void Function(AudioTrack track)? onOpenAlbum,
  void Function(AudioTrack track)? onOpenArtist,
  VoidCallback? onPlayFromHere,
}) {
  final audio = AudioScope.of(context);
  final controller = audio.controller;
  final favorite = isFavorite(audio, track);
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheet) {
      void act(VoidCallback action) {
        Navigator.pop(sheet);
        action();
      }

      return SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheet).height * 0.8,
          ),
          child: ListView(
            shrinkWrap: true,
            children: [
              ListTile(
                leading: AudioArtwork(track: track),
                title: Text(track.title, maxLines: 2),
                subtitle: Text(track.artist, maxLines: 1),
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.play_arrow_rounded),
                title: const Text('Play'),
                onTap: () =>
                    act(() => unawaited(controller.playTracks([track]))),
              ),
              if (onPlayFromHere != null)
                ListTile(
                  leading: const Icon(Icons.low_priority),
                  title: const Text('Play from here'),
                  subtitle: const Text('Continues with the rest of this list.'),
                  onTap: () => act(onPlayFromHere),
                ),
              ListTile(
                leading: const Icon(Icons.playlist_play),
                title: const Text('Play next'),
                onTap: () => act(() {
                  unawaited(controller.playNext([track]));
                  showAudioMessage(context, 'Playing next.');
                }),
              ),
              ListTile(
                leading: const Icon(Icons.queue_music),
                title: const Text('Add to queue'),
                onTap: () => act(() {
                  unawaited(controller.addToQueue([track]));
                  showAudioMessage(context, 'Added to queue.');
                }),
              ),
              if (canFavorite(track)) ...[
                ListTile(
                  leading: const Icon(Icons.playlist_add),
                  title: const Text('Add to playlist'),
                  onTap: () => act(() => addToPlaylist(context, [track])),
                ),
                ListTile(
                  leading: Icon(
                    favorite ? Icons.star_rounded : Icons.star_outline_rounded,
                  ),
                  title: Text(
                    favorite ? 'Remove from Favorites' : 'Add to Favorites',
                  ),
                  onTap: () => act(
                    () => setFavorite(context, [track], favorite: !favorite),
                  ),
                ),
              ],
              if (onOpenAlbum != null && track.tags.album != null)
                ListTile(
                  leading: const Icon(Icons.album_outlined),
                  title: Text('Go to ${track.album}', maxLines: 1),
                  onTap: () => act(() => onOpenAlbum(track)),
                ),
              if (onOpenArtist != null && track.tags.artist != null)
                ListTile(
                  leading: const Icon(Icons.person_outline),
                  title: Text('Go to ${track.artist}', maxLines: 1),
                  onTap: () => act(() => onOpenArtist(track)),
                ),
              for (final action in extra)
                ListTile(
                  leading: Icon(action.icon),
                  title: Text(action.label),
                  onTap: () => act(action.onSelected),
                ),
              ListTile(
                leading: const Icon(Icons.lyrics_outlined),
                title: const Text('View lyrics'),
                subtitle: switch (audio.store
                    .addedLyricsFor(track.reference)
                    ?.sourceName) {
                  final sourceName? => Text(
                    'Offline: $sourceName',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  null => null,
                },
                trailing: TextButton.icon(
                  onPressed: () =>
                      act(() => pickAndSaveOfflineLyrics(context, track)),
                  icon: const Icon(Icons.note_add_outlined, size: 18),
                  label: Text(
                    audio.store.hasAddedLyrics(track.reference)
                        ? 'Replace'
                        : 'Add .lrc',
                  ),
                ),
                onTap: () => act(
                  () => Navigator.of(context).push<void>(
                    PortaPageRoute(builder: (_) => LyricsScreen(track: track)),
                  ),
                ),
              ),
              if (track.folder != null)
                ListTile(
                  leading: const Icon(Icons.folder_open_outlined),
                  title: const Text('Locate in storage'),
                  subtitle: Text(
                    track.folder!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onTap: () => act(() => locateInExplore(context, track)),
                ),
              if (onShowInfo != null)
                ListTile(
                  leading: const Icon(Icons.info_outline),
                  title: const Text('File information'),
                  onTap: () => act(() => onShowInfo(track)),
                ),
              if (audio.loadedLibrary != null)
                ListTile(
                  leading: const Icon(Icons.edit_outlined),
                  title: const Text('Edit track details'),
                  subtitle: const Text(
                    'Saved in PORTA. The file is not changed.',
                  ),
                  onTap: () => act(() => editTrackDetails(context, track)),
                ),
              if (canShareFiles) ...[
                ListTile(
                  leading: const Icon(Icons.share_outlined),
                  title: const Text('Share'),
                  onTap: () => act(() => unawaited(shareTrack(context, track))),
                ),
                ListTile(
                  leading: const Icon(Icons.open_in_new),
                  title: const Text('Open with…'),
                  onTap: () =>
                      act(() => unawaited(openTrackWith(context, track))),
                ),
              ],
              if (TrackFiles.canChange(track) &&
                  audio.loadedLibrary != null) ...[
                ListTile(
                  leading: const Icon(Icons.file_copy_outlined),
                  title: const Text('Copy to…'),
                  onTap: () => act(
                    () => unawaited(
                      copyOrMoveTrackDialog(context, track, move: false),
                    ),
                  ),
                ),
                ListTile(
                  leading: const Icon(Icons.drive_file_move_outlined),
                  title: const Text('Move to…'),
                  onTap: () => act(
                    () => unawaited(
                      copyOrMoveTrackDialog(context, track, move: true),
                    ),
                  ),
                ),
                if (HavenScope.read(context) != null)
                  ListTile(
                    leading: const Icon(Icons.lock_outline),
                    title: const Text('Move to Haven'),
                    onTap: () => act(
                      () => unawaited(moveTracksToHaven(context, [track])),
                    ),
                  ),
                ListTile(
                  leading: const Icon(Icons.drive_file_rename_outline),
                  title: const Text('Rename file'),
                  onTap: () =>
                      act(() => unawaited(renameTrackDialog(context, track))),
                ),
                ListTile(
                  leading: Icon(
                    Icons.delete_outline,
                    color: Theme.of(sheet).colorScheme.error,
                  ),
                  title: const Text('Delete…'),
                  subtitle: const Text('Move to the bin, or delete for good.'),
                  onTap: () =>
                      act(() => unawaited(deleteTrackFiles(context, [track]))),
                ),
              ],
              if (audio.loadedLibrary != null)
                ListTile(
                  leading: const Icon(Icons.visibility_off_outlined),
                  title: const Text('Hide from library'),
                  subtitle: const Text(
                    'The file stays on your device. Unhide it in Audio settings.',
                  ),
                  onTap: () => act(() => hideFromLibrary(context, track)),
                ),
            ],
          ),
        ),
      );
    },
  );
}
