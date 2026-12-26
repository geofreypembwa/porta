import 'package:material_ui/material_ui.dart';

/// The shared fade-and-lift transition for surfaces opened on top of a
/// workspace, such as Queue and Now Playing.
class PortaPageRoute<T> extends PageRouteBuilder<T> {
  PortaPageRoute({required WidgetBuilder builder, super.settings})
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
          return SlideTransition(
            position: Tween(
              begin: const Offset(0, 0.06),
              end: Offset.zero,
            ).animate(curve),
            child: FadeTransition(opacity: curve, child: child),
          );
        },
      );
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
