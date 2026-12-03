import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../../app/porta_theme.dart';
import '../../../shared/text_prompt_dialog.dart';

import '../../library/local_library.dart';
import '../../media/media_format.dart' show playbackTime;
import '../data/video_store.dart';
import '../domain/video_item.dart';
import '../video_services.dart';
import 'video_tint.dart';

String videoTime(Duration? value) => value == null ? '' : playbackTime(value);

String plural(int count, String one, [String? many]) =>
    '$count ${count == 1 ? one : many ?? '${one}s'}';

String shortDate(DateTime date) =>
    '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

void showVideoMessage(BuildContext context, String message) {
  ScaffoldMessenger.maybeOf(context)
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

/// Runs a store change and reports failures in a snack bar.
Future<bool> runVideoAction(
  BuildContext context,
  Future<void> Function() action, {
  String? success,
}) async {
  try {
    await action();
    if (success != null && context.mounted) showVideoMessage(context, success);
    return true;
  } on VideoStoreLimit catch (error) {
    if (context.mounted) showVideoMessage(context, error.message);
  } on VideoStoreFailure catch (error) {
    if (context.mounted) showVideoMessage(context, error.message);
  } on LibraryLimit {
    if (context.mounted) {
      showVideoMessage(
        context,
        'Favorites is full. Remove some favorites first.',
      );
    }
  } on LibraryFailure catch (error) {
    if (context.mounted) showVideoMessage(context, error.message);
  }
  return false;
}

Future<bool> confirmVideoAction(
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
Future<String?> askVideoText(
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

/// A scrollable bottom sheet with a title, used for every Video menu.
Future<T?> showVideoSheet<T>(
  BuildContext context, {
  required String title,
  required List<Widget> Function(BuildContext sheet) children,
  Listenable? listenable,
}) => showModalBottomSheet<T>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  builder: (sheet) {
    Widget body(BuildContext context) => ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.only(bottom: 16),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
          child: Text(title, style: Theme.of(context).textTheme.titleMedium),
        ),
        ...children(context),
      ],
    );
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(sheet).height * 0.85,
        ),
        child: listenable == null
            ? body(sheet)
            : ListenableBuilder(
                listenable: listenable,
                builder: (context, _) => body(context),
              ),
      ),
    );
  },
);

// Favorites -------------------------------------------------------------------

bool isVideoFavorite(VideoServices video, VideoItem item) =>
    video.localLibrary?.isFavorite(item.libraryFile) ?? false;

bool isLibraryVideo(VideoItem item) =>
    item.reference.scheme == 'file' || item.reference.scheme == 'content';

Future<void> setVideoFavorite(
  BuildContext context,
  List<VideoItem> items, {
  required bool favorite,
}) async {
  final library = VideoScope.of(context).localLibrary;
  final files = [
    for (final item in items)
      if (isLibraryVideo(item)) item.libraryFile,
  ];
  if (library == null || files.isEmpty) return;
  await runVideoAction(
    context,
    () => library.setMembership(files, include: favorite),
    success: favorite ? 'Added to Favorites.' : 'Removed from Favorites.',
  );
}

// Playlists -------------------------------------------------------------------

Future<void> addVideosToPlaylist(
  BuildContext context,
  List<VideoItem> items,
) async {
  final store = VideoScope.of(context).store;
  final files = [
    for (final item in items)
      if (isLibraryVideo(item)) item.libraryFile,
  ];
  if (files.isEmpty) {
    showVideoMessage(
      context,
      'Videos opened only for this session can’t be added to playlists.',
    );
    return;
  }
  const create = '\u0000new';
  final choice = await showVideoSheet<String>(
    context,
    title: 'Add ${plural(files.length, 'video')} to a playlist',
    children: (sheet) => [
      ListTile(
        leading: const Icon(Icons.add),
        title: const Text('New playlist'),
        onTap: () => Navigator.pop(sheet, create),
      ),
      for (final playlist in store.playlists)
        ListTile(
          leading: const Icon(Icons.video_library_outlined),
          title: Text(playlist.name),
          subtitle: Text(plural(playlist.entries.length, 'video')),
          onTap: () => Navigator.pop(sheet, playlist.id),
        ),
    ],
  );
  if (choice == null || !context.mounted) return;
  if (choice == create) {
    final name = await askVideoText(
      context,
      title: 'New playlist',
      label: 'Playlist name',
      action: 'Create',
    );
    if (name == null || !context.mounted) return;
    await runVideoAction(
      context,
      () => store.createPlaylist(name, files: files),
      success: 'Playlist created.',
    );
  } else {
    await runVideoAction(
      context,
      () => store.addToPlaylist(choice, files),
      success: 'Added to playlist.',
    );
  }
}

// Thumbnails ------------------------------------------------------------------

/// A video thumbnail with duration and watch progress. Thumbnails are read
/// from PORTA's bounded cache on Android; other platforms show a placeholder.
class VideoThumbnail extends StatefulWidget {
  const VideoThumbnail({
    super.key,
    required this.item,
    this.width = 120,
    this.showDuration = true,
    this.progress,
    this.watched = false,
    this.onTint,
  });

  final VideoItem item;
  final double width;
  final bool showDuration;
  final double? progress;
  final bool watched;

  /// Receives the thumbnail's colour once the picture is ready.
  final ValueChanged<VideoTint>? onTint;

  @override
  State<VideoThumbnail> createState() => _VideoThumbnailState();
}

class _VideoThumbnailState extends State<VideoThumbnail> {
  Future<String?>? _path;
  Uri? _for;

  void _load() {
    final video = VideoScope.maybeOf(context);
    if (_for == widget.item.reference && _path != null) return;
    _for = widget.item.reference;
    _path = video == null || !video.store.settings.thumbnails
        ? null
        : video.platform.thumbnail(
            widget.item.reference,
            width: (widget.width * MediaQuery.devicePixelRatioOf(context))
                .round()
                .clamp(96, 640),
          );
    final reference = widget.item.reference;
    unawaited(
      _path?.then((path) async {
        if (path == null || widget.onTint == null) return;
        final tint = await VideoTints.read(reference, path);
        if (tint != null && mounted && _for == reference) {
          widget.onTint?.call(tint);
        }
      }),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _load();
  }

  @override
  void didUpdateWidget(VideoThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.reference != widget.item.reference) {
      _path = null;
      _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final placeholder = ColoredBox(
      color: colors.surfaceContainerHigh,
      child: Center(
        child: Icon(
          Icons.movie_outlined,
          color: colors.onSurfaceVariant,
          size: widget.width * 0.25,
        ),
      ),
    );
    final pixels = (widget.width * MediaQuery.devicePixelRatioOf(context))
        .round();
    final duration = widget.item.duration;
    return ExcludeSemantics(
      child: SizedBox(
        width: widget.width,
        child: AspectRatio(
          aspectRatio: 16 / 9,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (_path == null)
                  placeholder
                else
                  FutureBuilder<String?>(
                    future: _path,
                    builder: (context, snapshot) {
                      final path = snapshot.data;
                      if (path == null) return placeholder;
                      return Image.file(
                        File(path),
                        fit: BoxFit.cover,
                        cacheWidth: pixels,
                        gaplessPlayback: true,
                        errorBuilder: (_, _, _) => placeholder,
                      );
                    },
                  ),
                if (widget.showDuration && duration != null)
                  Positioned(
                    right: 4,
                    bottom: widget.progress == null ? 4 : 7,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: const Color(0xCC000000),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 1,
                        ),
                        child: Text(
                          videoTime(duration),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                          ),
                        ),
                      ),
                    ),
                  ),
                if (widget.watched)
                  const Positioned(
                    left: 4,
                    top: 4,
                    child: Icon(
                      Icons.check_circle,
                      color: portaEmber,
                      size: 18,
                    ),
                  ),
                if (widget.progress case final progress?)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: LinearProgressIndicator(
                      value: progress,
                      minHeight: 3,
                      backgroundColor: const Color(0x66000000),
                      color: portaEmber,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
