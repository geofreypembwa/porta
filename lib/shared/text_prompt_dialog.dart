import 'package:material_ui/material_ui.dart';

/// Asks for one line (or a few lines) of text. Returns null when cancelled.
///
/// The dialog's own [State] owns the [TextEditingController] and disposes it
/// in [State.dispose], which runs only after the closing animation finishes
/// and the route is removed. Disposing it when the returned future completes
/// is too early: the dialog is still on screen animating out and its
/// TextField still listens to the controller. That use-after-dispose broke
/// the closing dialog's build and then tripped Flutter's
/// `_dependents.isEmpty` assertion when the route was removed.
Future<String?> showTextPrompt(
  BuildContext context, {
  required String title,
  required String label,
  required String action,
  String initial = '',
  int maxLength = 80,
  int maxLines = 1,
}) => showDialog<String>(
  context: context,
  builder: (_) => TextPromptDialog(
    title: title,
    label: label,
    action: action,
    initial: initial,
    maxLength: maxLength,
    maxLines: maxLines,
  ),
);

class TextPromptDialog extends StatefulWidget {
  const TextPromptDialog({
    super.key,
    required this.title,
    required this.label,
    required this.action,
    this.initial = '',
    this.maxLength = 80,
    this.maxLines = 1,
  });

  final String title;
  final String label;
  final String action;
  final String initial;
  final int maxLength;
  final int maxLines;

  @override
  State<TextPromptDialog> createState() => _TextPromptDialogState();
}

class _TextPromptDialogState extends State<TextPromptDialog> {
  late final _controller = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() => Navigator.pop(context, _controller.text);

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: TextField(
      controller: _controller,
      autofocus: true,
      maxLength: widget.maxLength,
      maxLines: widget.maxLines,
      minLines: 1,
      decoration: InputDecoration(labelText: widget.label),
      onSubmitted: widget.maxLines == 1 ? (_) => _submit() : null,
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _submit, child: Text(widget.action)),
    ],
  );
}
