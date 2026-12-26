import 'dart:async';
import 'dart:ui';

import 'package:material_ui/material_ui.dart';

import '../domain/video_item.dart';
import '../video_services.dart';
import 'film_page.dart';
import 'video_common.dart';
import 'video_list_view.dart';

/// The one film at the top of Movies: its poster over a blurred, wide copy of
/// itself, what is known about it, and one button to watch it.
class MovieSpotlight extends StatelessWidget {
  const MovieSpotlight({super.key, required this.movie});

  final VideoItem movie;

  @override
  Widget build(BuildContext context) {
    final store = VideoScope.of(context).store;
    final saved = store.position(movie.reference);
    return FilmFilesBuilder(
      movie: movie,
      builder: (context, files) {
        final details = store.details(movie.reference);
        final found = store.found('${movie.reference}');
        final title = movie.customTitle ?? files.title ?? movie.title;
        final picture =
            store.poster(movie.reference) ?? files.poster ?? found?.poster;
        final about =
            files.plot ??
            (found == null || found.overview.isEmpty ? null : found.overview);
        final facts = [
          if (details.year ?? files.year ?? found?.year case final year?)
            '$year',
          if (movie.duration case final length?) videoTime(length),
          ?movie.resolutionLabel,
        ].join(' · ');
        final large = MediaQuery.textScalerOf(context).scale(14) > 18;
        const soft = Color(0xD9FFFFFF);
        return Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(20),
            child: Material(
              color: Colors.black,
              child: InkWell(
                onTap: () => openFilmPage(context, movie),
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: ExcludeSemantics(
                        child: ImageFiltered(
                          imageFilter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
                          child: FilmPoster(movie: movie, picture: picture),
                        ),
                      ),
                    ),
                    const Positioned.fill(
                      child: ColoredBox(color: Color(0x99000000)),
                    ),
                    Padding(
                      padding: const EdgeInsets.all(14),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: SizedBox(
                              width: 112,
                              height: 168,
                              child: ExcludeSemantics(
                                child: FilmPoster(
                                  movie: movie,
                                  picture: picture,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              spacing: 6,
                              children: [
                                Text(
                                  title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 20,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                if (facts.isNotEmpty)
                                  Text(
                                    facts,
                                    style: const TextStyle(color: soft),
                                  ),
                                if (about != null && !large)
                                  Text(
                                    about,
                                    maxLines: 3,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: soft,
                                      fontSize: 13,
                                    ),
                                  ),
                                if (saved != null)
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(2),
                                    child: LinearProgressIndicator(
                                      value: saved.progress,
                                      minHeight: 3,
                                      backgroundColor: Colors.white24,
                                    ),
                                  ),
                                FilledButton.icon(
                                  icon: const Icon(Icons.play_arrow_rounded),
                                  label: Text(
                                    saved == null ? 'Play' : 'Resume',
                                  ),
                                  onPressed: () => unawaited(
                                    playVideos(context, [
                                      movie,
                                    ], startAt: saved?.position),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
