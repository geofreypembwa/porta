import 'package:material_ui/material_ui.dart';

import '../video_services.dart';
import 'movies_view.dart' show isMusicVideoIn;
import 'video_list_view.dart';

/// Videos' Music tab: the music videos, with Play all and Shuffle.
class MusicVideosView extends StatelessWidget {
  const MusicVideosView({super.key});

  @override
  Widget build(BuildContext context) {
    final video = VideoScope.of(context);
    final library = video.loadedLibrary!;
    return ListenableBuilder(
      listenable: Listenable.merge([library, video.store]),
      builder: (context, _) => VideoListView(
        listKey: 'music',
        continuous: true,
        items: [
          for (final item in library.items.followedBy(library.musicOnly))
            if (isMusicVideoIn(video, item)) item,
        ],
        emptyMessage: library.loading
            ? 'Looking for music videos…'
            : 'Videos kept in folders with songs appear here. To add another '
                  'one, choose “Show in Music videos” in its menu.',
      ),
    );
  }
}
