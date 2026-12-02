import 'package:material_ui/material_ui.dart';

import '../viewers/viewer_chrome.dart';

import '../../shared/text_prompt_dialog.dart';
import '../files/file_access.dart';
import 'document_content.dart';
import 'domain/document_item.dart';
import 'reading_tracker.dart';
import 'static_html_view.dart';
import 'text_document_view.dart';
import 'text_format.dart';

class DocumentScreen extends StatefulWidget {
  const DocumentScreen({super.key, required this.file, required this.format});

  final SelectedFile file;
  final TextFormat format;

  @override
  State<DocumentScreen> createState() => _DocumentScreenState();
}

class _DocumentScreenState extends State<DocumentScreen> {
  late final _content = DocumentContent.load(widget.file, widget.format);
  final _reader = TextReaderController();
  ReadingTracker? _tracker;
  int _line = 0;
  int _lines = 0;
  bool _source = false;
  bool _wrap = true;
  bool _search = false;
  double _size = 16;

  @override
  void initState() {
    super.initState();
    _tracker = ReadingTracker.of(context, widget.file);
    _content.then((content) {
      if (!mounted) return;
      setState(() => _lines = content.lineCount);
      if (widget.format == TextFormat.html) return;
      _tracker?.offerResume(context, (position) {
        if (position.unit == PositionUnit.line && mounted) {
          _reader.goToLine(position.index);
        }
      });
    }, onError: (Object _) {});
  }

  @override
  void dispose() {
    _tracker?.close();
    super.dispose();
  }

  void _lineChanged(int line) {
    if (line != _line) setState(() => _line = line);
    _tracker?.update(PositionUnit.line, line, total: _lines);
  }

  Future<void> _goToLine() async {
    final text = await showTextPrompt(
      context,
      title: 'Go to line',
      label: 'Line number (1 to $_lines)',
      action: 'Go',
      maxLength: 9,
    );
    if (text == null || !mounted) return;
    final line = int.tryParse(text.trim());
    if (line == null || line < 1 || line > _lines) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text('Enter a line number from 1 to $_lines.')),
      );
      return;
    }
    _reader.goToLine(line - 1);
  }

  @override
  Widget build(BuildContext context) {
    final isHtml = widget.format == TextFormat.html;
    final textMode = !isHtml || _source;
    return Scaffold(
      appBar: ViewerAppBar(
        file: widget.file.details,
        format: widget.format.label,
      ),
      body: SafeArea(
        child: FutureBuilder(
          future: _content,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              final message = switch (snapshot.error) {
                FileReadException(failure: FileReadFailure.tooLarge) =>
                  'This document exceeds the 512 KiB text preview limit.',
                FormatException() => 'This file contains binary data, so it cannot be shown as text.',
                _ => 'Porta could not read the selected document.',
              };
              return ViewerStatus.error(message);
            }
            final content = snapshot.data;
            if (content == null) {
              return const ViewerStatus.loading('Opening document…');
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  alignment: WrapAlignment.center,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (content.encoding != 'UTF-8')
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: Text('Read as ${content.encoding}'),
                      ),
                    IconButton(
                      tooltip: 'Decrease text size',
                      onPressed: _size <= 12
                          ? null
                          : () => setState(() => _size -= 2),
                      icon: const Icon(Icons.text_decrease),
                    ),
                    Text('${_size.round()} px'),
                    IconButton(
                      tooltip: 'Increase text size',
                      onPressed: _size >= 30
                          ? null
                          : () => setState(() => _size += 2),
                      icon: const Icon(Icons.text_increase),
                    ),
                    if (textMode) ...[
                      IconButton(
                        tooltip: _wrap
                            ? 'Disable line wrapping'
                            : 'Enable line wrapping',
                        isSelected: _wrap,
                        onPressed: () => setState(() => _wrap = !_wrap),
                        icon: const Icon(Icons.wrap_text),
                      ),
                      IconButton(
                        tooltip: _search
                            ? 'Close document search'
                            : 'Search document',
                        onPressed: () => setState(() => _search = !_search),
                        icon: Icon(_search ? Icons.close : Icons.search),
                      ),
                      TextButton(
                        onPressed: _goToLine,
                        child: Text('Line ${_line + 1} of $_lines'),
                      ),
                    ],
                    if (isHtml)
                      TextButton.icon(
                        onPressed: () => setState(() => _source = !_source),
                        icon: Icon(
                          _source ? Icons.article_outlined : Icons.code,
                        ),
                        label: Text(_source ? 'View preview' : 'View source'),
                      ),
                  ],
                ),
                const Divider(height: 1),
                Expanded(
                  child: textMode
                      ? TextDocumentView(
                          content: content,
                          textSize: _size,
                          wrap: _wrap,
                          showSearch: _search,
                          monospace: widget.format != TextFormat.plain,
                          controller: _reader,
                          onLine: _lineChanged,
                        )
                      : StaticHtmlView(
                          document: content.preview!,
                          textSize: _size,
                        ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
