import 'package:material_ui/material_ui.dart';

import '../../shared/bottom_chrome.dart';
import '../audio/presentation/mini_player.dart';
import '../video/presentation/video_mini_player.dart';
import 'premium_dock.dart';

/// PORTA's bottom layer: the video mini-player, the audio mini-player and,
/// on phones, the navigation dock, in that order from top to bottom.
///
/// Home and every library workspace build this same widget in the same place.
/// On phones it carries one shared [Hero] tag, so while a workspace opens or
/// closes the layer flies from its old position to the identical new one:
/// it stays still instead of sliding or zooming with the page. Hiding while
/// scrolling comes from the shared [BottomChromeController].
class PortaBottomChrome extends StatelessWidget {
  const PortaBottomChrome({super.key, this.dock});

  /// The phone dock. Null on desktop, where the sidebar navigates and the
  /// chrome holds only the mini-players.
  final PremiumDock? dock;

  static const heroTag = 'porta-bottom-chrome';

  @override
  Widget build(BuildContext context) {
    final layer = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [const VideoMiniPlayer(), const MiniPlayer(), ?dock],
    );
    if (dock == null) return layer;
    return Hero(
      tag: heroTag,
      // The layer never changes size or content between the two routes, so
      // the destination's own widget is used during the short flight.
      child: BottomChromeSlide(child: layer),
    );
  }
}
