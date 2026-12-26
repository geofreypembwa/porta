import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../preview/preview_key.dart';
import '../../preview/preview.dart';
import '../../preview/video_preview.dart';
import '../../../shared/dock_insets.dart';
import '../../../shared/sort_sheet.dart';
import '../domain/shows.dart';
import '../domain/video_item.dart';
import '../video_services.dart';
import 'film_page.dart';
import 'movie_spotlight.dart';
import 'video_collections.dart';
import 'video_common.dart';
import 'video_list_view.dart';

/// Whether Videos counts [item] as a film.
bool isMovieIn(VideoServices video, VideoItem item) =>
    video.store.record(item.reference)?.movie ??
    (!isMusicVideoIn(video, item) &&
        isMovie(
          item,
          chosen: (_) => null,
          inSeries: (reference) => video.store.record(reference)?.series,
        ));

/// The person's word first, then where the file is kept.
bool isMusicVideoIn(VideoServices video, VideoItem item) =>
    video.store.record(item.reference)?.music ??
    // Without sound it is no music, wherever it is kept.
    (item.info.hasAudio != false &&
        item.details.byteLength != 0 &&
        (video.loadedLibrary?.keptAsMusic(item) ?? false));

/// The orders a wall of posters can be in.
const _movieSorts = [
  VideoSort.title,
  VideoSort.modified,
  VideoSort.added,
  VideoSort.duration,
  VideoSort.size,
  VideoSort.lastWatched,
];

/// Videos' Movies tab: films as a wall of posters, newest first, under the
/// ones that are part-way through.
class MoviesView extends StatefulWidget {
  const MoviesView({super.key});

  @override
  State<MoviesView> createState() => _MoviesViewState();
}

class _MoviesViewState extends State<MoviesView> {
  /// Only films with this tag, or all of them.
  String? _tag;

  @override
  Widget build(BuildContext context) {
    final video = VideoScope.of(context);
    final library = video.loadedLibrary!;
    return ListenableBuilder(
      listenable: Listenable.merge([library, video.store]),
      builder: (context, _) {
        final saved = video.store.sortFor('movies');
        final asked = VideoSort.values.asNameMap()[saved?.$1];
        final sort = _movieSorts.contains(asked) ? asked! : VideoSort.modified;
        final descending = asked == sort ? saved!.$2 : sort.words.bigEndFirst;
        final all = sortVideos(
          [
            for (final item in library.items)
              if (isMovieIn(video, item)) item,
          ],
          sort,
          descending: descending,
          store: video.store,
        );
        final tags = {
          for (final item in all) ...video.store.details(item.reference).tags,
        }.toList()..sort();
        final tag = tags.contains(_tag) ? _tag : null;
        final movies = [
          for (final item in all)
            if (tag == null ||
                video.store.details(item.reference).tags.contains(tag))
              item,
        ];
        if (all.isEmpty) {
          return ListView(
            children: [
              Padding(
                padding: const EdgeInsets.all(32),
                child: Text(
                  library.loading || library.readingDetails
                      ? 'Looking for movies…'
                      : 'Videos of 40 minutes or more appear here. To add '
                            'another one, choose “Show in Movies” in its menu.',
                  textAlign: TextAlign.center,
                ),
              ),
            ],
          );
        }
        final text = MediaQuery.textScalerOf(context);
        return CustomScrollView(
          key: const PageStorageKey('movies'),
          slivers: [
            SliverToBoxAdapter(
              child: ContinueWatchingStrip(
                only: (item) => isMovieIn(video, item),
              ),
            ),
            if (_spotlight(video, movies) case final film?)
              SliverToBoxAdapter(
                child: MovieSpotlight(
                  key: ValueKey(film.reference),
                  movie: film,
                ),
              ),
            if (tags.isNotEmpty)
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                sliver: SliverToBoxAdapter(
                  child: Wrap(
                    spacing: 8,
                    children: [
                      for (final name in tags)
                        FilterChip(
                          label: Text(name),
                          selected: name == tag,
                          onSelected: (on) =>
                              setState(() => _tag = on ? name : null),
                        ),
                    ],
                  ),
                ),
              ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              sliver: SliverToBoxAdapter(
                child: Row(
                  children: [
                    Expanded(child: Text(plural(movies.length, 'movie'))),
                    SortButton(
                      options: _movieSorts,
                      sort: sort,
                      descending: descending,
                      changed: sort != VideoSort.modified || !descending,
                      visualDensity: VisualDensity.compact,
                      onChanged: (sort, descending) => unawaited(
                        runVideoAction(
                          context,
                          () => video.store.setSort(
                            'movies',
                            sort.name,
                            descending,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                12,
                0,
                12,
                24 + bottomOverlayClearance(context),
              ),
              sliver: SliverLayoutBuilder(
                builder: (context, constraints) {
                  const gap = 12.0;
                  final room = constraints.crossAxisExtent;
                  final columns = (room / 170).ceil().clamp(2, 12);
                  final width = (room - gap * (columns - 1)) / columns;
                  return SliverGrid.builder(
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: columns,
                      mainAxisSpacing: gap,
                      crossAxisSpacing: gap,
                      // A 2:3 poster and two lines of title at any text size.
                      mainAxisExtent: width * 1.5 + 8 + text.scale(14) * 3,
                    ),
                    itemCount: movies.length,
                    itemBuilder: (context, index) => _Poster(
                      key: ValueKey(movies[index].reference),
                      movie: movies[index],
                      onHold: () => unawaited(
                        showFilePreview(
                          context,
                          count: movies.length,
                          index: movies.indexOf(movies[index]),
                          entry: (i) => videoPreviewEntry(
                            movies[i],
                            platform: video.platform,
                            open: () => openFilmPage(context, movies[i]),
                            menu: () =>
                                unawaited(showVideoActions(context, movies[i])),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }
}

/// The first film in [movies] not yet started, once there are enough films
/// for one to stand out.
VideoItem? _spotlight(VideoServices video, List<VideoItem> movies) {
  if (movies.length < 3) return null;
  for (final movie in movies) {
    if (video.store.position(movie.reference) == null &&
        video.store.watchState(movie.reference) != WatchState.watched) {
      return movie;
    }
  }
  return null;
}

class _Poster extends StatelessWidget {
  const _Poster({super.key, required this.movie, required this.onHold});

  final VideoItem movie;
  final VoidCallback onHold;

  @override
  Widget build(BuildContext context) {
    final video = VideoScope.of(context);
    final saved = video.store.position(movie.reference);
    final watched =
        video.store.watchState(movie.reference) == WatchState.watched;
    return FilmFilesBuilder(
      movie: movie,
      builder: (context, files) {
        final title = movie.customTitle ?? files.title ?? movie.title;
        // The person's picture, then one beside the file, then TMDB's.
        final picture =
            video.store.poster(movie.reference) ??
            files.poster ??
            video.store.found('${movie.reference}')?.poster;
        return PreviewKey(
          onPreview: onHold,
          child: Semantics(
            button: true,
            label: '$title${watched ? ', watched' : ''}',
            excludeSemantics: true,
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () => openFilmPage(context, movie),
              onLongPress: onHold,
              onSecondaryTap: () => unawaited(showVideoActions(context, movie)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          FilmPoster(movie: movie, picture: picture),
                          if (watched)
                            const Positioned(
                              top: 6,
                              right: 6,
                              child: Icon(
                                Icons.check_circle,
                                color: Colors.white,
                              ),
                            ),
                          if (saved != null)
                            Align(
                              alignment: Alignment.bottomCenter,
                              child: LinearProgressIndicator(
                                value: saved.progress,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
