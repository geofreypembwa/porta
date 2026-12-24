import 'package:material_ui/material_ui.dart';

/// Shows a short message at the bottom of the screen. It replaces the one that
/// is showing, so messages never queue up behind each other.
///
/// Messages with a button, such as Undo, build their own [SnackBar].
void showMessage(BuildContext context, String message) =>
    ScaffoldMessenger.maybeOf(context)?.say(message);

extension PlainMessages on ScaffoldMessengerState {
  /// [showMessage] for code that outlives the screen it started on.
  void say(String message) {
    hideCurrentSnackBar();
    showSnackBar(SnackBar(content: Text(message)));
  }
}
