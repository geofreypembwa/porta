import 'package:material_ui/material_ui.dart';

/// How PORTA moves. Screens, dialogs, sheets and menus take their movement
/// from the theme and Flutter; these are for what PORTA animates itself.
abstract final class PortaMotion {
  /// A small change in place: a fade, an icon, a chip, a card popping up.
  static const quick = Duration(milliseconds: 160);

  /// A card, panel or row arriving, leaving or changing size.
  static const standard = Duration(milliseconds: 220);

  /// Something that grows to fill the screen.
  static const large = Duration(milliseconds: 320);

  static const enter = Curves.easeOutCubic;
  static const exit = Curves.easeInCubic;

  /// From one place to another, staying on screen.
  static const move = Curves.easeInOutCubic;

  /// [duration], or nothing when the system asks for less motion.
  static Duration of(BuildContext context, [Duration duration = standard]) =>
      MediaQuery.disableAnimationsOf(context) ? Duration.zero : duration;
}
