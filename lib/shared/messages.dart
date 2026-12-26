import 'package:material_ui/material_ui.dart';

/// Shows a short message at the bottom of the screen. It replaces the one that
/// is showing, so messages never queue up behind each other.
///
/// A message with a button, such as Undo, is [offerMessage].
void showMessage(BuildContext context, String message) =>
    ScaffoldMessenger.maybeOf(context)?.say(message);

/// How long a message with a button stays.
const offerDuration = Duration(seconds: 8);

/// A short message with one button, such as Undo. It goes away by itself.
void offerMessage(
  BuildContext context,
  String message, {
  required String action,
  required VoidCallback onPressed,
  EdgeInsets? margin,
}) =>
    ScaffoldMessenger.maybeOf(context)
        ?.offer(message, action: action, onPressed: onPressed, margin: margin);

extension PlainMessages on ScaffoldMessengerState {
  /// [showMessage] for code that outlives the screen it started on.
  void say(String message) {
    hideCurrentSnackBar();
    showSnackBar(SnackBar(content: Text(message)));
  }

  /// [offerMessage] for code that outlives the screen it started on.
  void offer(
    String message, {
    required String action,
    required VoidCallback onPressed,
    // Room to leave below, for a bar floating over the screen.
    EdgeInsets? margin,
  }) {
    hideCurrentSnackBar();
    showSnackBar(
      SnackBar(
        content: Text(message),
        persist: false,
        duration: offerDuration,
        margin: margin,
        action: SnackBarAction(label: action, onPressed: onPressed),
      ),
    );
  }
}
