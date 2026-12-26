import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// On a computer, Space looks inside the file under the pointer, or the one
/// that has the focus. A click still opens it.
class PreviewKey extends StatefulWidget {
  const PreviewKey({super.key, required this.onPreview, required this.child});

  /// Null for rows that cannot be previewed, such as folders.
  final VoidCallback? onPreview;
  final Widget child;

  @override
  State<PreviewKey> createState() => _PreviewKeyState();
}

class _PreviewKeyState extends State<PreviewKey> {
  bool _hovered = false;
  bool _focused = false;
  bool _listening = false;

  void _listen() {
    final wanted = (_hovered || _focused) && widget.onPreview != null;
    if (wanted == _listening) return;
    _listening = wanted;
    wanted
        ? FocusManager.instance.addEarlyKeyEventHandler(_key)
        : FocusManager.instance.removeEarlyKeyEventHandler(_key);
  }

  KeyEventResult _key(KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.space ||
        !(ModalRoute.of(context)?.isCurrent ?? true) ||
        // A text field keeps its Space.
        FocusManager.instance.primaryFocus?.context
                ?.findAncestorStateOfType<EditableTextState>() !=
            null) {
      return KeyEventResult.ignored;
    }
    widget.onPreview!();
    return KeyEventResult.handled;
  }

  @override
  void dispose() {
    if (_listening) FocusManager.instance.removeEarlyKeyEventHandler(_key);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MouseRegion(
    onEnter: (_) {
      _hovered = true;
      _listen();
    },
    onExit: (_) {
      _hovered = false;
      _listen();
    },
    child: Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (focused) {
        _focused = focused;
        _listen();
      },
      child: widget.child,
    ),
  );
}
