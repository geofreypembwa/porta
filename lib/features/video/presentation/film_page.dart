import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:material_ui/material_ui.dart';

import '../../../shared/list_notice.dart';
import '../../../shared/dock_insets.dart';
import '../../../shared/messages.dart';
import '../data/film_files.dart';
import '../data/video_store.dart';
import '../../files/system_file_picker.dart';
import '../../files/file_access.dart';
import '../domain/shows.dart';
import '../domain/video_item.dart';
import '../video_services.dart';
import 'clip_cover.dart';
import 'details_editor.dart';
import 'video_collections.dart';
import 'find_details.dart';
import 'video_common.dart';
import 'video_list_view.dart';

/// A film's poster: a picture beside the file, or else a frame of it. A frame
/// is wide, so the whole of it sits over a blurred copy.
class FilmPoster extends StatelessWidget {
  const FilmPoster({super.key, required this.movie, this.picture});

  final VideoItem movie;
  final String? picture;

  @override
  Widget build(BuildContext context) {
    final frame = Stack(
      fit: StackFit.expand,
      children: [
        ImageFiltered(
          imageFilter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
          child: ClipCover(clip: movie),
        ),
        const ColoredBox(color: Color(0x55000000)),
        ClipCover(clip: movie, fit: BoxFit.contain),
      ],
    );
    return switch (picture) {
      final path? => Image.file(
        File(path),
        fit: BoxFit.cover,
        cacheWidth: 480,
        excludeFromSemantics: true,
        errorBuilder: (_, _, _) => frame,
      ),
      null => frame,
    };
  }
}

/// Reads the files beside [movie] once, and again if it becomes another file.
class FilmFilesBuilder extends StatefulWidget {
  const FilmFilesBuilder({
    super.key,
    required this.movie,
    required this.builder,
  });

  final VideoItem movie;
  final Widget Function(BuildContext context, FilmFiles files) builder;

  @override
  State<FilmFilesBuilder> createState() => _FilmFilesBuilderState();
}

class _FilmFilesBuilderState extends State<FilmFilesBuilder> {
  late Future<FilmFiles> _files = readFilmFiles(widget.movie);

  @override
  void didUpdateWidget(FilmFilesBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.movie.reference != widget.movie.reference) {
      _files = readFilmFiles(widget.movie);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<FilmFiles>(
    future: _files,
    builder: (context, snapshot) =>
        widget.builder(context, snapshot.data ?? FilmFiles.none),
  );
}

void openFilmPage(BuildContext context, VideoItem movie) => unawaited(
  Navigator.of(context).push<void>(
    MaterialPageRoute(builder: (_) => FilmPage(reference: movie.reference)),
  ),
);

/// One film: its poster, what is known about it, and how to watch it.
class FilmPage extends StatelessWidget {
  const FilmPage({
    super.key,
    required this.reference,
    this.pickPicture = pickSystemFile,
  });

  final Uri reference;
  final Future<SelectedFile?> Function() pickPicture;

  @override
  Widget build(BuildContext context) =>
      videoLibraryBuilder(context, (context, library) {
        final movie = library.item(reference);
        if (movie == null) {
          return const VideoPage(
            title: 'Movie',
            body: ListNotice('This video is no longer here.'),
          );
        }
        return FilmFilesBuilder(
          movie: movie,
          builder: (context, files) => _page(context, movie, files),
        );
      });

  /// Copies a picture the person picks; the original is not touched.
  Future<void> _choosePoster(BuildContext context, VideoStore store) async {
    final file = await pickPicture();
    if (file == null) return;
    var kept = false;
    try {
      final bytes = await file.access.readAll(
        maxBytes: VideoStore.maxPosterBytes,
      );
      kept = await store.setPoster(reference, bytes);
    } on Exception {
      kept = false;
    } finally {
      await file.releaseSelection?.call();
    }
    if (!kept && context.mounted) {
      showMessage(context, 'Choose a JPEG, PNG or WebP picture up to 8 MB.');
    }
  }

  Widget _page(BuildContext context, VideoItem movie, FilmFiles files) {
    final video = VideoScope.of(context);
    final store = video.store;
    final details = store.details(movie.reference);
    final saved = store.position(movie.reference);
    final favorite = isVideoFavorite(video, movie);
    // What the person wrote wins over the file beside the film.
    final found = store.found('${movie.reference}');
    final title = movie.customTitle ?? files.title ?? movie.title;
    final year = details.year ?? files.year ?? found?.year;
    final facts = [
      ?year?.toString(),
      if (movie.duration case final length?) videoTime(length),
      ?movie.resolutionLabel,
      ?movie.format,
      movie.details.sizeLabel,
    ].join(' · ');

    Future<void> edit() async {
      final edited = await editDetails(
        context,
        details: details,
        title: movie.customTitle ?? '',
      );
      if (edited == null || !context.mounted) return;
      video.loadedLibrary?.rename(movie.reference, edited.title);
      await runVideoAction(
        context,
        () => store.setDetails(movie.reference, edited.details),
      );
    }

    final text = Theme.of(context).textTheme;
    final about = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 12,
      children: [
        Text(title, style: text.headlineSmall),
        Text(facts, style: text.bodySmall),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              icon: const Icon(Icons.play_arrow_rounded),
              label: Text(
                saved == null
                    ? 'Play'
                    : 'Resume from ${videoTime(saved.position)}',
              ),
              onPressed: () => unawaited(
                playVideos(context, [movie], startAt: saved?.position),
              ),
            ),
            if (saved != null)
              OutlinedButton(
                onPressed: () => unawaited(() async {
                  await store.clearPosition(movie.reference);
                  if (context.mounted) await playVideos(context, [movie]);
                }()),
                child: const Text('Start over'),
              ),
            IconButton(
              tooltip: favorite ? 'Remove from Favorites' : 'Add to Favorites',
              isSelected: favorite,
              icon: const Icon(Icons.star_border_rounded),
              selectedIcon: const Icon(Icons.star_rounded),
              onPressed: () => unawaited(
                setVideoFavorite(context, [movie], favorite: !favorite),
              ),
            ),
            IconButton(
              tooltip: store.isWatchLater(movie.reference)
                  ? 'Remove from Watch later'
                  : 'Watch later',
              isSelected: store.isWatchLater(movie.reference),
              icon: const Icon(Icons.watch_later_outlined),
              selectedIcon: const Icon(Icons.watch_later),
              onPressed: () => unawaited(
                runVideoAction(
                  context,
                  () => store.setWatchLater(
                    movie.libraryFile,
                    !store.isWatchLater(movie.reference),
                  ),
                ),
              ),
            ),
            IconButton(
              tooltip: 'Choose a poster picture',
              icon: const Icon(Icons.image_outlined),
              onPressed: () => unawaited(_choosePoster(context, store)),
            ),
            if (store.poster(movie.reference) != null)
              IconButton(
                tooltip: 'Remove my poster',
                icon: const Icon(Icons.hide_image_outlined),
                onPressed: () => unawaited(
                  runVideoAction(
                    context,
                    () => store.setPoster(movie.reference, null),
                  ),
                ),
              ),
            IconButton(
              tooltip: 'Add to playlist',
              icon: const Icon(Icons.playlist_add),
              onPressed: () => unawaited(addVideosToPlaylist(context, [movie])),
            ),
          ],
        ),
        DetailsSummary(
          stars: details.stars,
          tags: details.tags.isEmpty ? files.genres : details.tags,
          note: details.note,
        ),
        if (files.plot case final plot?)
          Text(plot)
        else if (found != null && found.overview.isNotEmpty)
          Text(found.overview),
        FindDetailsButtons(
          store: store,
          foundKey: '${movie.reference}',
          title: searchTitleOf(
            movie.customTitle ?? files.title ?? movie.filename,
          ),
          series: false,
        ),
        if (found != null) const TmdbCredit(),
        if (files.subtitles.isNotEmpty)
          Text(
            'Subtitle files: ${files.subtitles.map((s) => s.language ?? s.name).join(', ')}',
            style: text.bodySmall,
          ),
      ],
    );
    final poster = ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: AspectRatio(
        aspectRatio: 2 / 3,
        child: FilmPoster(
          movie: movie,
          // The person's picture, then one beside the file, then TMDB's.
          picture:
              store.poster(movie.reference) ?? files.poster ?? found?.poster,
        ),
      ),
    );
    return VideoPage(
      title: 'Movie',
      actions: [
        IconButton(
          tooltip: 'Edit details',
          icon: const Icon(Icons.edit_outlined),
          onPressed: () => unawaited(edit()),
        ),
        IconButton(
          tooltip: 'More options for $title',
          icon: const Icon(Icons.more_vert),
          onPressed: () => unawaited(showVideoActions(context, movie)),
        ),
      ],
      body: LayoutBuilder(
        builder: (context, bounds) {
          final wide = bounds.maxWidth > bounds.maxHeight;
          return ListView(
            padding: EdgeInsets.fromLTRB(
              16,
              16,
              16,
              24 + bottomOverlayClearance(context),
            ),
            children: [
              if (wide)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 20,
                  children: [
                    SizedBox(width: 160, child: poster),
                    Expanded(child: about),
                  ],
                )
              else ...[
                Center(child: SizedBox(width: 220, child: poster)),
                const SizedBox(height: 16),
                about,
              ],
            ],
          );
        },
      ),
    );
  }
}
