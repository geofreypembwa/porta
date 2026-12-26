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
  bool fileName = false,
  String? Function(String text)? check,
}) => showDialog<String>(
  context: context,
  builder: (_) => TextPromptDialog(
    title: title,
    label: label,
    action: action,
    initial: initial,
    maxLength: maxLength,
    maxLines: maxLines,
    fileName: fileName,
    check: check,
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
    this.fileName = false,
    this.check,
  });

  final String title;
  final String label;
  final String action;
  final String initial;
  final int maxLength;
  final int maxLines;

  /// Selects the name without its extension, so typing keeps the file's type.
  final bool fileName;

  /// What is wrong with the text, or null. While something is, the dialog
  /// stays open with what was typed.
  final String? Function(String text)? check;

  @override
  State<TextPromptDialog> createState() => _TextPromptDialogState();
}

class _TextPromptDialogState extends State<TextPromptDialog> {
  late final _controller = TextEditingController(text: widget.initial);

  String? _problem;

  @override
  void initState() {
    super.initState();
    if (!widget.fileName) return;
    final dot = widget.initial.lastIndexOf('.');
    _controller.selection = TextSelection(
      baseOffset: 0,
      extentOffset: dot > 0 ? dot : widget.initial.length,
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final problem = widget.check?.call(_controller.text);
    if (problem != null) {
      setState(() => _problem = problem);
      return;
    }
    Navigator.pop(context, _controller.text);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: TextField(
      controller: _controller,
      autofocus: true,
      maxLength: widget.maxLength,
      maxLines: widget.maxLines,
      minLines: 1,
      decoration: InputDecoration(
        labelText: widget.label,
        errorText: _problem,
        errorMaxLines: 3,
      ),
      onChanged: (_) {
        if (_problem != null) setState(() => _problem = null);
      },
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
