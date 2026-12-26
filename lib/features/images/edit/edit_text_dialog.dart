import 'package:material_ui/material_ui.dart';

/// Asks for the words to put on a picture, starting from [old]. Null when the
/// person cancels; empty takes [old] away.
Future<String?> askForText(BuildContext context, String? old) =>
    showDialog<String>(context: context, builder: (_) => _TextDialog(old));

class _TextDialog extends StatefulWidget {
  const _TextDialog(this.old);

  final String? old;

  @override
  State<_TextDialog> createState() => _TextDialogState();
}

class _TextDialogState extends State<_TextDialog> {
  late final _words = TextEditingController(text: widget.old);

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.old == null ? 'Add words' : 'Change words'),
    content: TextField(
      controller: _words,
      autofocus: true,
      minLines: 1,
      maxLines: 4,
      maxLength: 200,
      textCapitalization: TextCapitalization.sentences,
      decoration: const InputDecoration(labelText: 'Words'),
    ),
    actions: [
      if (widget.old != null)
        TextButton(
          onPressed: () => Navigator.pop(context, ''),
          child: const Text('Remove'),
        ),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, _words.text),
        child: const Text('Done'),
      ),
    ],
  );
}
