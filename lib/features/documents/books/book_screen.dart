import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../files/file_access.dart';
import '../../viewers/reader_shell.dart';
import '../../viewers/viewer_chrome.dart';
import '../document_services.dart';
import '../domain/document_item.dart';
import '../formats/markdown_view.dart';
import '../presentation/reader_text.dart';
import '../reading_tracker.dart';
import '../simple/compound_file.dart';
import 'book.dart';
import 'epub.dart';
import 'fb2.dart';
import 'mobi.dart';
import 'web_archive.dart';
import 'xps.dart';

/// The largest book file, much of which is often pictures.
const bookByteLimit = 128 * 1024 * 1024;

enum BookKind {
  epub('EPUB', 'book'),
  fb2('FictionBook', 'book'),
  mobi('MOBI', 'book'),
  webArchive('Web archive', 'page'),
  xps('XPS', 'document');

  const BookKind(this.label, this.noun);
  final String label;

  /// What to call it in a message.
  final String noun;
}

// Top level, so that only plain data goes to the other isolate.
Future<Book> readBook(Uint8List bytes, BookKind kind) => Isolate.run(
  () => switch (kind) {
    BookKind.epub => readEpub(bytes),
    BookKind.fb2 => readFb2(bytes),
    BookKind.mobi => readMobi(bytes),
    BookKind.webArchive => readWebArchive(bytes),
    BookKind.xps => readXps(bytes),
  },
);

/// A book, read a part at a time, that opens where it was left.
class BookScreen extends StatefulWidget {
  const BookScreen({super.key, required this.file, required this.kind});

  final SelectedFile file;
  final BookKind kind;

  @override
  State<BookScreen> createState() => _BookScreenState();
}

class _BookScreenState extends State<BookScreen> {
  late final Future<Book> _book = _load();
  final _scroll = ScrollController();
  ReadingTracker? _tracker;
  int _part = 0;
  int _percent = 0;

  /// The size of the text at the usual setting.
  static const _textSize = 18.0;

  Future<Book> _load() async {
    final bytes = await widget.file.readWhole(maxBytes: bookByteLimit);
    return readBook(bytes, widget.kind);
  }

  @override
  void initState() {
    super.initState();
    _tracker = ReadingTracker.of(context, widget.file);
    _scroll.addListener(_scrolled);
    _book.then((book) {
      if (!mounted) return;
      _tracker?.offerResume(context, (position) {
        if (position.unit != PositionUnit.part || !mounted) return;
        final percent = int.tryParse(
          (position.detail ?? '').replaceAll('%', ''),
        );
        _go(book, position.index, percent: percent ?? 0);
      });
    }, onError: (Object _) {});
  }

  @override
  void dispose() {
    _tracker?.close();
    _scroll.dispose();
    super.dispose();
  }

  void _scrolled() {
    if (!_scroll.hasClients) return;
    final end = _scroll.position.maxScrollExtent;
    final percent = end <= 0 ? 0 : (_scroll.offset / end * 100).round();
    if (percent == _percent) return;
    _percent = percent.clamp(0, 100);
    _remember();
  }

  int _total = 0;

  void _remember() => _tracker?.update(
    PositionUnit.part,
    _part,
    total: _total,
    detail: _percent == 0 ? null : '$_percent%',
  );

  void _go(Book book, int part, {int percent = 0}) {
    setState(() {
      _part = part.clamp(0, book.parts.length - 1);
      _percent = percent.clamp(0, 100);
      _total = book.parts.length;
    });
    _remember();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final wanted = _percent;
      _scroll.jumpTo(_scroll.position.maxScrollExtent * wanted / 100);
    });
  }

  Future<void> _contents(Book book) async {
    final chapters = [
      for (var i = 0; i < book.parts.length; i++)
        if (!book.parts[i].continued) i,
    ];
    final current = chapters.lastWhere((i) => i <= _part, orElse: () => 0);
    final chosen = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.75,
          ),
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: chapters.length + 1,
            itemBuilder: (context, index) {
              if (index == 0) {
                return ListTile(
                  title: Text(
                    book.title ?? 'Contents',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  subtitle: book.author == null ? null : Text(book.author!),
                );
              }
              final part = chapters[index - 1];
              return ListTile(
                selected: part == current,
                title: Text(book.parts[part].title),
                onTap: () => Navigator.of(context).pop(part),
              );
            },
          ),
        ),
      ),
    );
    if (chosen != null && mounted) _go(book, chosen);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: FutureBuilder(
      future: _book,
      builder: (context, snapshot) {
        final book = snapshot.data;
        if (book != null) _total = book.parts.length;
        return ReaderShell(
          pinned: book == null,
          badge: book == null ? null : '${_part + 1} / ${book.parts.length}',
          top: ViewerAppBar(
            file: widget.file.details,
            format: widget.kind.label,
            subtitle: book?.parts[_part].title,
          ),
          bottom: book == null ? null : _bar(book),
          body: (context, bars) {
            if (snapshot.error case final error?) {
              return ViewerStatus.error(switch (error) {
                SimpleViewException(problem: SimpleViewProblem.protected) =>
                  'This ${widget.kind.noun} is locked with DRM or a password, '
                      'so PORTA cannot show it. PORTA does not remove locks.',
                SimpleViewException() => error.problem.message,
                FileReadException(failure: FileReadFailure.tooLarge) =>
                  'This ${widget.kind.noun} is larger than PORTA can open (128 MB).',
                _ => 'PORTA could not read this ${widget.kind.noun}.',
              });
            }
            if (book == null) {
              return ViewerStatus.loading('Opening ${widget.kind.noun}…');
            }
            return ListenableBuilder(
              listenable:
                  DocumentScope.read(context)?.store ??
                  const AlwaysStoppedAnimation(0),
              builder: (context, _) => MarkdownView(
                // A part of its own starts at its own top.
                key: ValueKey(_part),
                blocks: book.parts[_part].blocks,
                textSize: _textSize * readerScaleOf(context),
                topInset: bars.top,
                controller: _scroll,
                end: _next(book),
              ),
            );
          },
        );
      },
    ),
  );

  /// Where to go at the end of a part, when there is more.
  Widget? _next(Book book) {
    if (_part >= book.parts.length - 1) return null;
    final part = book.parts[_part + 1];
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Center(
        child: FilledButton.tonalIcon(
          onPressed: () => _go(book, _part + 1),
          icon: const Icon(Icons.chevron_right),
          label: Text(
            part.continued ? 'Continue' : 'Next: ${part.title}',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ),
    );
  }

  Widget _bar(Book book) => Padding(
    padding: const EdgeInsets.fromLTRB(8, 4, 8, 6),
    child: Wrap(
      spacing: 4,
      alignment: WrapAlignment.spaceEvenly,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        const ReaderSizeControls(),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: 'Previous part',
              onPressed: _part == 0 ? null : () => _go(book, _part - 1),
              icon: const Icon(Icons.chevron_left),
            ),
            TextButton.icon(
              onPressed: () => unawaited(_contents(book)),
              icon: const Icon(Icons.toc),
              label: const Text('Contents'),
            ),
            IconButton(
              tooltip: 'Next part',
              onPressed: _part >= book.parts.length - 1
                  ? null
                  : () => _go(book, _part + 1),
              icon: const Icon(Icons.chevron_right),
            ),
          ],
        ),
      ],
    ),
  );
}
