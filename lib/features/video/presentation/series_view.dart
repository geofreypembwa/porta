import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../../shared/list_notice.dart';
import '../../../shared/cover_card.dart';
import '../../../shared/dock_insets.dart';
import '../data/video_library.dart';
import '../data/video_store.dart';
import '../domain/shows.dart';
import '../domain/video_item.dart';
import '../video_services.dart';
import 'movies_view.dart' show isMusicVideoIn;
import 'clip_cover.dart';
import 'details_editor.dart';
import 'video_collections.dart';
import 'find_details.dart';
import 'video_common.dart';
import 'video_list_view.dart';

List<Show> showsIn(VideoServices video, VideoLibrary library) => showsAmong(
  library.items.where((item) => !isMusicVideoIn(video, item)),
  isMovie: (reference) => video.store.record(reference)?.movie,
  inSeries: (reference) => video.store.record(reference)?.series,
);

bool _watched(VideoServices video, VideoItem item) =>
    video.store.watchState(item.reference) == WatchState.watched;

/// Videos' Series tab: one card for each show.
class SeriesView extends StatelessWidget {
  const SeriesView({super.key});

  @override
  Widget build(BuildContext context) {
    final video = VideoScope.of(context);
    final library = video.loadedLibrary!;
    return ListenableBuilder(
      listenable: Listenable.merge([library, video.store]),
      builder: (context, _) {
        final shows = showsIn(video, library);
        if (shows.isEmpty) {
          return ListView(
            children: const [
              Padding(
                padding: EdgeInsets.all(32),
                child: Text(
                  'Episodes are recognized by a name such as “Show S01E02”, '
                  'or a folder such as “Show/Season 1”.',
                  textAlign: TextAlign.center,
                ),
              ),
            ],
          );
        }
        return CoverGrid(
          padding: EdgeInsets.fromLTRB(
            12,
            12,
            12,
            24 + bottomOverlayClearance(context),
          ),
          itemCount: shows.length,
          itemBuilder: (context, index) {
            final show = shows[index];
            final left = show.videos
                .where((item) => !_watched(video, item))
                .length;
            return CoverCard(
              key: ValueKey(show.key),
              title: show.name,
              detail: [
                plural(show.episodes.length, 'episode'),
                left == 0 ? 'watched' : '$left to watch',
              ].join(' · '),
              icon: Icons.tv_outlined,
              cover: switch (video.store
                  .found(VideoStore.showFoundKey(show.key))
                  ?.poster) {
                final poster? => Image.file(
                  File(poster),
                  fit: BoxFit.cover,
                  cacheWidth: 480,
                  excludeFromSemantics: true,
                  errorBuilder: (_, _, _) => ClipCover(clip: show.videos.first),
                ),
                null => ClipCover(clip: show.videos.first),
              },
              onTap: () => unawaited(
                Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) => ShowScreen(showKey: show.key),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}

/// One show: what to watch next, then its episodes by season.
class ShowScreen extends StatefulWidget {
  const ShowScreen({super.key, required this.showKey});

  final String showKey;

  @override
  State<ShowScreen> createState() => _ShowScreenState();
}

class _ShowScreenState extends State<ShowScreen> {
  int? _season;

  @override
  Widget build(BuildContext context) => videoLibraryBuilder(context, (
    context,
    library,
  ) {
    final video = VideoScope.of(context);
    final show = showsIn(
      video,
      library,
    ).where((show) => show.key == widget.showKey).firstOrNull;
    if (show == null) {
      return const VideoPage(
        title: 'Series',
        body: ListNotice('No episodes are left here.'),
      );
    }
    final next = show.nextUp((item) => _watched(video, item));
    final seasons = show.seasons;
    // Opens on the season being watched.
    final wanted =
        _season ??
        show.episodes.where((entry) => entry.$2 == next).firstOrNull?.$1.season;
    final season = seasons.contains(wanted) ? wanted! : seasons.first;
    final details = video.store.showDetails(show.key);
    return VideoPage(
      title: show.name,
      actions: [
        IconButton(
          tooltip: 'Edit details',
          icon: const Icon(Icons.edit_outlined),
          onPressed: () => unawaited(() async {
            final edited = await editDetails(context, details: details);
            if (edited == null || !context.mounted) return;
            await runVideoAction(
              context,
              () => video.store.setShowDetails(show.key, edited.details),
            );
          }()),
        ),
      ],
      body: VideoListView(
        key: ValueKey(season),
        listKey: 'series',
        // Episode order unless the person picks another.
        defaultSort: VideoSort.original,
        sorts: VideoSort.values,
        items: [
          for (final (episode, item) in show.episodes)
            if (episode.season == season) item,
        ],
        continuous: true,
        header: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [
              if (video.store.found(VideoStore.showFoundKey(show.key))
                  case final found?) ...[
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 12,
                  children: [
                    if (found.poster case final poster?)
                      ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: Image.file(
                          File(poster),
                          width: 96,
                          height: 144,
                          fit: BoxFit.cover,
                          excludeFromSemantics: true,
                          errorBuilder: (_, _, _) => const SizedBox.shrink(),
                        ),
                      ),
                    Expanded(
                      child: Text(
                        found.overview,
                        maxLines: 7,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                const TmdbCredit(),
              ],
              FindDetailsButtons(
                store: video.store,
                foundKey: VideoStore.showFoundKey(show.key),
                title: show.name,
                series: true,
              ),
              if (!details.isEmpty) ...[
                if (details.year case final year?) Text('$year'),
                DetailsSummary(
                  stars: details.stars,
                  tags: details.tags,
                  note: details.note,
                ),
              ],
              if (next != null)
                FilledButton.icon(
                  icon: const Icon(Icons.play_arrow_rounded),
                  label: Text(
                    'Next: ${next.title}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onPressed: () => unawaited(
                    playVideos(
                      context,
                      show.videos,
                      start: show.videos.indexOf(next),
                      continuous: true,
                      startAt: video.store.position(next.reference)?.position,
                    ),
                  ),
                ),
              if (seasons.length > 1)
                Wrap(
                  spacing: 8,
                  children: [
                    for (final number in seasons)
                      ChoiceChip(
                        label: Text('Season $number'),
                        selected: number == season,
                        onSelected: (_) => setState(() => _season = number),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  });
}
