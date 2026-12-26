import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'pdf_arrange_screen.dart';
import 'pdf_file_tools.dart';
import 'pdf_page_tools.dart';
import '../../shared/messages.dart';
import '../files/saved_message.dart';
import '../../shared/file_labels.dart';

/// The tools that save new files made from one PDF. Reached from a PDF's menu in
/// Documents and Browse. The PDF is only read; nothing is overwritten.
Future<void> showPdfTools(
  BuildContext context, {
  required Uri reference,
  required String name,
  VoidCallback? onChanged,
}) {
  final tools = [
    _Tool(
      Icons.swap_vert,
      'Arrange pages…',
      'Change the order, and add pages from other PDFs or pictures.',
      (context) => openPdfArrange(
        context,
        reference: reference,
        name: name,
        onChanged: onChanged,
      ),
    ),
    _Tool(
      Icons.call_split,
      'Split…',
      'Into several PDFs, by page ranges or every few pages.',
      (context) => _split(context, reference, onChanged),
    ),
    _Tool(
      Icons.compress,
      'Make smaller…',
      'A copy made of pictures of the pages.',
      (context) => _shrink(context, reference, onChanged),
    ),
    _Tool(
      Icons.image_outlined,
      'Save pages as pictures…',
      'One PNG for each page.',
      (context) => _pictures(context, reference, onChanged),
    ),
    _Tool(
      Icons.subject,
      'Extract text',
      'The words of the PDF as a text file.',
      (context) => _text(context, reference, onChanged),
    ),
  ];
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    // As tall as its list, so the last tool is not hidden below the edge.
    isScrollControlled: true,
    useSafeArea: true,
    builder: (sheet) => SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: [
          ListTile(
            title: Text(name, maxLines: 2, overflow: TextOverflow.ellipsis),
            subtitle: const Text('PDF tools. Each one saves a new file.'),
          ),
          for (final tool in tools)
            ListTile(
              leading: Icon(tool.icon),
              title: Text(tool.title),
              subtitle: Text(tool.subtitle),
              onTap: () {
                Navigator.pop(sheet);
                if (context.mounted) unawaited(tool.run(context));
              },
            ),
        ],
      ),
    ),
  );
}

class _Tool {
  const _Tool(this.icon, this.title, this.subtitle, this.run);

  final IconData icon;
  final String title;
  final String subtitle;
  final Future<void> Function(BuildContext context) run;
}

String _names(List<Uri> files) {
  final names = [for (final file in files) file.pathSegments.last];
  return names.length <= 2
      ? names.join(' and ')
      : '${names.first} and ${names.length - 1} more';
}

/// Asks how small, then saves a smaller copy of the PDF at [reference] and
/// says what came of it. Where the copy is, or null when none was saved.
Future<Uri?> makeSmallerPdf(
  BuildContext context,
  Uri reference, {
  VoidCallback? onChanged,
}) => _shrink(context, reference, onChanged);

/// Runs [work], keeping the person told: a note while it runs, then what was
/// saved or why nothing was. Gives the saved file, if any.
Future<Uri?> _run(
  BuildContext context,
  String working,
  Future<(String, Uri?)> Function() work,
  VoidCallback? onChanged,
) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final navigator = Navigator.maybeOf(context);
  showMessage(context, working);
  try {
    final (message, saved) = await work();
    onChanged?.call();
    sayOpenable(messenger, navigator, message, saved);
    return saved;
  } on PdfToolException catch (error) {
    if (context.mounted) showMessage(context, error.message);
    return null;
  }
}

Future<int?> _count(BuildContext context, Uri reference) async {
  try {
    return await PdfFileTools.pageCount(reference);
  } on PdfToolException catch (error) {
    if (context.mounted) showMessage(context, error.message);
    return null;
  }
}

Future<void> _split(
  BuildContext context,
  Uri reference,
  VoidCallback? onChanged,
) async {
  final total = await _count(context, reference);
  if (total == null || !context.mounted) return;
  if (total < 2) {
    showMessage(
      context,
      'This PDF has only one page, so there is nothing to split.',
    );
    return;
  }
  final groups = await showDialog<List<List<int>>>(
    context: context,
    builder: (_) => _SplitDialog(total: total),
  );
  if (groups == null || !context.mounted) return;
  await _run(context, 'Splitting…', () async {
    final files = await PdfFileTools.split(reference, groups);
    return ('Saved ${_names(files)}', files.firstOrNull);
  }, onChanged);
}

Future<Uri?> _shrink(
  BuildContext context,
  Uri reference,
  VoidCallback? onChanged,
) async {
  final level = await showDialog<ShrinkLevel>(
    context: context,
    builder: (dialog) => SimpleDialog(
      title: const Text('Make a smaller copy'),
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(24, 0, 24, 8),
          child: Text(
            'The copy is made of pictures of the pages, so its text can no longer be selected or searched. A PDF that is already small may not shrink; then nothing is saved.',
          ),
        ),
        for (final level in ShrinkLevel.values)
          ListTile(
            title: Text(level.label),
            subtitle: Text(level.description),
            onTap: () => Navigator.pop(dialog, level),
          ),
      ],
    ),
  );
  if (level == null || !context.mounted) return null;
  return _run(context, 'Making a smaller copy…', () async {
    final result = await PdfFileTools.shrink(reference, level: level);
    return (
      'Saved ${result.saved.pathSegments.last}: '
          '${sizeLabel(result.before)} became ${sizeLabel(result.after)}.',
      result.saved,
    );
  }, onChanged);
}

Future<void> _pictures(
  BuildContext context,
  Uri reference,
  VoidCallback? onChanged,
) async {
  final total = await _count(context, reference);
  if (total == null || !context.mounted) return;
  final pages = await showDialog<List<int>>(
    context: context,
    builder: (_) => _PicturesDialog(total: total),
  );
  if (pages == null || !context.mounted) return;
  await _run(context, 'Saving pictures…', () async {
    final files = await PdfFileTools.pagesToPictures(reference, pages);
    return ('Saved ${_names(files)}', files.firstOrNull);
  }, onChanged);
}

Future<void> _text(
  BuildContext context,
  Uri reference,
  VoidCallback? onChanged,
) => _run(context, 'Reading the text…', () async {
  final file = await PdfFileTools.extractText(reference);
  return ('Saved ${file.pathSegments.last}', file);
}, onChanged);

class _SplitDialog extends StatefulWidget {
  const _SplitDialog({required this.total});

  final int total;

  @override
  State<_SplitDialog> createState() => _SplitDialogState();
}

class _SplitDialogState extends State<_SplitDialog> {
  bool _byRanges = false;
  final _every = TextEditingController(text: '1');
  final _ranges = TextEditingController();
  String? _problem;

  @override
  void dispose() {
    _every.dispose();
    _ranges.dispose();
    super.dispose();
  }

  void _submit() {
    try {
      final groups = _byRanges
          ? parsePageGroups(_ranges.text, widget.total)
          : everyNPages(widget.total, int.tryParse(_every.text.trim()) ?? 0);
      if (groups.length > maxSplitParts) {
        throw const PdfToolException(
          'That would make more than $maxSplitParts files.',
        );
      }
      Navigator.pop(context, groups);
    } on PdfToolException catch (error) {
      setState(() => _problem = error.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Split'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('This PDF has ${widget.total} pages.'),
            const SizedBox(height: 8),
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: false, label: Text('Every N pages')),
                ButtonSegment(value: true, label: Text('Page ranges')),
              ],
              selected: {_byRanges},
              onSelectionChanged: (value) => setState(() {
                _byRanges = value.single;
                _problem = null;
              }),
            ),
            const SizedBox(height: 12),
            if (_byRanges)
              TextField(
                controller: _ranges,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: 'Pages',
                  helperText: 'Each comma makes a file: 1-3, 5, 7-9',
                  helperMaxLines: 3,
                ),
                onSubmitted: (_) => _submit(),
              )
            else
              TextField(
                controller: _every,
                autofocus: true,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Pages in each file',
                ),
                onSubmitted: (_) => _submit(),
              ),
            if (_problem != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _problem!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _submit, child: const Text('Split')),
      ],
    );
  }
}

class _PicturesDialog extends StatefulWidget {
  const _PicturesDialog({required this.total});

  final int total;

  @override
  State<_PicturesDialog> createState() => _PicturesDialogState();
}

class _PicturesDialogState extends State<_PicturesDialog> {
  final _pages = TextEditingController();
  String? _problem;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _submit() {
    try {
      final typed = _pages.text.trim();
      final pages = typed.isEmpty
          ? [for (var page = 1; page <= widget.total; page++) page]
          : [
              for (final group in parsePageGroups(typed, widget.total))
                ...group,
            ];
      if (pages.length > maxPictures) {
        throw const PdfToolException(
          'Choose at most $maxPictures pages at a time.',
        );
      }
      Navigator.pop(context, pages);
    } on PdfToolException catch (error) {
      setState(() => _problem = error.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Save pages as pictures'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('This PDF has ${widget.total} pages.'),
          const SizedBox(height: 8),
          TextField(
            controller: _pages,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: 'Pages',
              helperText: 'Leave empty for all pages, or type 1-3, 5',
              helperMaxLines: 3,
            ),
            onSubmitted: (_) => _submit(),
          ),
          if (_problem != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                _problem!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _submit, child: const Text('Save')),
      ],
    );
  }
}
