import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../viewers/reader_shell.dart';
import '../viewers/viewer_chrome.dart';

import '../../shared/text_prompt_dialog.dart';
import '../files/file_access.dart';
import 'document_content.dart';
import 'formats/info_cards_view.dart';
import 'formats/markdown_view.dart';
import 'simple/compound_file.dart';
import 'domain/document_item.dart';
import 'reading_tracker.dart';
import 'static_html_view.dart';
import 'text_document_view.dart';
import 'text_format.dart';
import '../../shared/messages.dart';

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

  /// Whether the format has its own view beside the words it is written in.
  bool get _hasView => const {
    TextFormat.html,
    TextFormat.markdown,
    TextFormat.contacts,
    TextFormat.calendar,
  }.contains(widget.format);

  @override
  void initState() {
    super.initState();
    _tracker = ReadingTracker.of(context, widget.file);
    _content.then((content) {
      if (!mounted) return;
      setState(() => _lines = content.lineCount);
      // The formatted views have no lines to return to.
      if (_hasView) return;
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

  /// What to say about how the words are shown, if anything.
  String? _note(DocumentContent? content) {
    if (content == null) return null;
    if (widget.format.extracted) {
      return 'Simple view: the words only, without layout or pictures.';
    }
    return content.encoding == 'UTF-8' ? null : 'Read as ${content.encoding}';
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
      showMessage(context, 'Enter a line number from 1 to $_lines.');
      return;
    }
    _reader.goToLine(line - 1);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: FutureBuilder(
        future: _content,
        builder: (context, snapshot) {
          final content = snapshot.data;
          // A file with nothing to make a view of shows its words.
          final hasView =
              _hasView &&
              (content == null ||
                  content.preview != null ||
                  content.blocks.isNotEmpty ||
                  content.cards.isNotEmpty);
          final textMode = !hasView || _source;
          return ReaderShell(
            pinned: content == null || _search,
            badge: content != null && textMode
                ? '${_line + 1} / $_lines'
                : null,
            top: ViewerAppBar(
              file: widget.file.details,
              format: widget.format.label,
              showInfo: false,
              actions: [
                if (content != null && textMode)
                  IconButton(
                    tooltip: _search
                        ? 'Close document search'
                        : 'Search document',
                    onPressed: () => setState(() => _search = !_search),
                    icon: Icon(_search ? Icons.close : Icons.search),
                  ),
                _menu(content),
              ],
            ),
            under: switch (_note(content)) {
              final note? => Padding(
                padding: const EdgeInsets.all(6),
                child: Text(note, textAlign: TextAlign.center),
              ),
              null => null,
            },
            bottom: content == null ? null : _bottomBar(hasView, textMode),
            body: (context, bars) {
              if (snapshot.hasError) {
                final message = switch (snapshot.error) {
                  SimpleViewException(:final problem) => problem.message,
                  FileReadException(failure: FileReadFailure.tooLarge) =>
                    widget.format.extracted
                        ? 'This file is larger than PORTA can open (64 MB).'
                        : 'This document exceeds the '
                              '${widget.format == TextFormat.html ? '512 KB' : '4 MB'} '
                              'text preview limit.',
                  FormatException() => 'This file contains binary data, so it cannot be shown as text.',
                  _ => 'PORTA could not read the selected document.',
                };
                return ViewerStatus.error(message);
              }
              if (content == null) {
                return const ViewerStatus.loading('Opening document…');
              }
              return textMode
                  ? TextDocumentView(
                      content: content,
                      textSize: _size,
                      wrap: _wrap,
                      showSearch: _search,
                      monospace:
                          widget.format != TextFormat.plain &&
                          !widget.format.extracted,
                      controller: _reader,
                      onLine: _lineChanged,
                      topInset: bars.top,
                    )
                  : switch (widget.format) {
                      TextFormat.markdown => MarkdownView(
                        blocks: content.blocks,
                        textSize: _size,
                        topInset: bars.top,
                      ),
                      TextFormat.contacts ||
                      TextFormat.calendar => InfoCardsView(
                        cards: content.cards,
                        icon: widget.format == TextFormat.contacts
                            ? Icons.person_outline
                            : Icons.event_outlined,
                        textSize: _size,
                        topInset: bars.top,
                      ),
                      _ => Padding(
                        padding: EdgeInsets.only(top: bars.top),
                        child: StaticHtmlView(
                          document: content.preview!,
                          textSize: _size,
                        ),
                      ),
                    };
            },
          );
        },
      ),
    );
  }

  Widget _menu(DocumentContent? content) => PopupMenuButton<String>(
    tooltip: 'More options',
    onSelected: (value) => unawaited(
      value == 'copy'
          ? copyWholeText(context, content!.text)
          : showFileInformation(
              context,
              widget.file.details,
              format: widget.format.label,
            ),
    ),
    itemBuilder: (_) => [
      if (content != null)
        PopupMenuItem(
          enabled: false,
          child: Text('Encoding: ${content.encoding}'),
        ),
      if (content != null)
        const PopupMenuItem(value: 'copy', child: Text('Copy all text')),
      const PopupMenuItem(value: 'info', child: Text('File information')),
    ],
  );

  Widget _bottomBar(bool hasView, bool textMode) => Padding(
    padding: const EdgeInsets.fromLTRB(8, 4, 8, 6),
    child: Wrap(
      spacing: 4,
      alignment: WrapAlignment.spaceEvenly,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: 'Decrease text size',
              onPressed: _size <= 12 ? null : () => setState(() => _size -= 2),
              icon: const Icon(Icons.text_decrease),
            ),
            Text('${_size.round()} px'),
            IconButton(
              tooltip: 'Increase text size',
              onPressed: _size >= 30 ? null : () => setState(() => _size += 2),
              icon: const Icon(Icons.text_increase),
            ),
          ],
        ),
        if (textMode) ...[
          ReaderAction(
            icon: Icons.wrap_text,
            label: 'Wrap',
            tooltip: _wrap ? 'Disable line wrapping' : 'Enable line wrapping',
            selected: _wrap,
            onPressed: () => setState(() => _wrap = !_wrap),
          ),
          TextButton(
            onPressed: _goToLine,
            child: Text('Line ${_line + 1} of $_lines'),
          ),
        ],
        if (hasView)
          TextButton.icon(
            onPressed: () => setState(() => _source = !_source),
            icon: Icon(_source ? Icons.article_outlined : Icons.code),
            label: Text(_source ? 'View preview' : 'View source'),
          ),
      ],
    ),
  );
}
