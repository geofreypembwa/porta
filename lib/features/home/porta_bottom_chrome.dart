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
/// it stays still instead of sliding or zooming with the page.
///
/// Scrolling hides only the dock ([BottomChromeController]). The
/// mini-players stay and move down into the dock's place, so playback
/// controls are always one tap away; once the dock is gone they keep clear
/// of the system navigation area.
class PortaBottomChrome extends StatelessWidget {
  const PortaBottomChrome({super.key, this.dock});

  /// The phone dock. Null on desktop, where the sidebar navigates and the
  /// chrome holds only the mini-players.
  final PremiumDock? dock;

  static const heroTag = 'porta-bottom-chrome';

  @override
  Widget build(BuildContext context) {
    final dock = this.dock;
    if (dock == null) {
      return const Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [VideoMiniPlayer(), MiniPlayer()],
      );
    }
    return Hero(
      tag: heroTag,
      flightShuttleBuilder: _shuttle,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const VideoMiniPlayer(),
          const MiniPlayer(),
          BottomChromeSlide(child: dock),
          const _SystemInset(),
        ],
      ),
    );
  }

  /// The layer usually has the same size on both routes, but not always
  /// (for example after a rotation, or while a mini-player grows in). The
  /// flight forces the shuttle to every size in between, so the layer keeps
  /// its natural height, sits on the bottom edge and is clipped, instead of
  /// being squeezed into an overflow.
  static Widget _shuttle(
    BuildContext flightContext,
    Animation<double> animation,
    HeroFlightDirection direction,
    BuildContext fromHeroContext,
    BuildContext toHeroContext,
  ) {
    final hero = toHeroContext.widget as Hero;
    return ClipRect(
      child: OverflowBox(
        alignment: Alignment.bottomCenter,
        minHeight: 0,
        maxHeight: double.infinity,
        child: hero.child,
      ),
    );
  }
}

/// The dock keeps the layer clear of the system navigation area. As it
/// hides, this space grows by the same inset, so the mini-players that take
/// its place never sit under the gesture bar.
class _SystemInset extends StatelessWidget {
  const _SystemInset();

  @override
  Widget build(BuildContext context) {
    final controller = BottomChromeScope.maybeOf(context);
    final inset = MediaQuery.viewPaddingOf(context).bottom;
    if (controller == null || inset == 0) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => SizedBox(height: inset * controller.hidden),
    );
  }
}
