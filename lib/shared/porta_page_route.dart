import 'package:material_ui/material_ui.dart';

/// A screen opened on top of a workspace. It moves as the theme says, so Audio
/// and every other section open and go back alike, predictive Back included.
class PortaPageRoute<T> extends MaterialPageRoute<T> {
  PortaPageRoute({required super.builder, super.settings});
}

/// Grows a screen out of one place, such as the picture that was tapped, and
/// shrinks it back there. Nothing moves when the system asks for less motion.
class GrowRoute<T> extends PageRouteBuilder<T> {
  GrowRoute({required WidgetBuilder builder, Alignment from = Alignment.center})
    : super(
        pageBuilder: (context, _, _) => builder(context),
        transitionDuration: const Duration(milliseconds: 240),
        reverseTransitionDuration: const Duration(milliseconds: 200),
        transitionsBuilder: (context, animation, _, child) {
          if (MediaQuery.disableAnimationsOf(context)) return child;
          final curve = CurvedAnimation(
            parent: animation,
            curve: Curves.easeOutCubic,
            reverseCurve: Curves.easeInCubic,
          );
          return ScaleTransition(
            alignment: from,
            scale: Tween(begin: 0.3, end: 1.0).animate(curve),
            child: FadeTransition(opacity: curve, child: child),
          );
        },
      );
}
