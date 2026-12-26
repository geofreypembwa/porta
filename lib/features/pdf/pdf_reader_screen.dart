import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';

import '../../shared/reader_find.dart';
import '../documents/document_services.dart';
import '../documents/presentation/reader_text.dart';

/// A text-only view of an open PDF: each page's text, reflowed to the screen
/// width, at a size the reader chooses. Nothing is drawn from the page, so it
/// is for reading, not for layout. A page with no text (a scan) says so.
class PdfReaderScreen extends StatefulWidget {
  const PdfReaderScreen({
    super.key,
    required this.document,
    this.startPage = 1,
  });

  final PdfDocument document;
  final int startPage;

  @override
  State<PdfReaderScreen> createState() => _PdfReaderScreenState();
}

class _PdfReaderScreenState extends State<PdfReaderScreen> {
  bool _finding = false;

  Widget _pages(double scale) => _PagesText(
    document: widget.document,
    scale: scale,
    startPage: widget.startPage,
    finding: _finding,
    onCloseFind: () => setState(() => _finding = false),
  );

  @override
  Widget build(BuildContext context) {
    final store = DocumentScope.read(context)?.store;
    return Scaffold(
      appBar: AppBar(
        // Room for the whole title beside the three buttons on a narrow phone.
        titleSpacing: 0,
        title: const Text('Reader view'),
        actions: [
          IconButton(
            tooltip: 'Find in text',
            onPressed: () => setState(() => _finding = true),
            icon: const Icon(Icons.search),
          ),
          const ReaderSizeControls(),
        ],
      ),
      body: SafeArea(
        child: store == null
            ? _pages(1)
            : ListenableBuilder(
                listenable: store,
                builder: (context, _) => _pages(store.readerScale),
              ),
      ),
    );
  }
}

/// The most pages and characters a search reads, so that a huge document
/// cannot fill the memory.
const _maxSearchPages = 2000;
const _maxSearchCharacters = 4 * 1024 * 1024;

class _PagesText extends StatefulWidget {
  const _PagesText({
    required this.document,
    required this.scale,
    required this.startPage,
    required this.finding,
    required this.onCloseFind,
  });

  final PdfDocument document;
  final double scale;
  final int startPage;
  final bool finding;
  final VoidCallback onCloseFind;

  @override
  State<_PagesText> createState() => _PagesTextState();
}

class _PagesTextState extends State<_PagesText> {
  static const _center = ValueKey('pdf-reader-center');

  final _texts = <int, Future<List<String>>>{};
  final _ready = <int, List<String>>{};
  final _scroll = ScrollController();
  final _target = GlobalKey();

  /// The first page shown. Earlier pages are one tap away.
  late int _from = (widget.startPage - 1).clamp(
    0,
    widget.document.pages.length - 1,
  );

  /// The page the list is laid out from. Jumping moves this, because a list of
  /// text of unknown height cannot scroll to a page.
  late int _anchor = _from;

  String _term = '';
  final _matches = <({int page, int paragraph, int start})>[];
  int _current = 0;

  /// Pages searched for [_term] so far, always the first ones.
  int _searched = 0;
  int _characters = 0;

  /// Changes when the reading of pages is cancelled.
  int _run = 0;
  bool _reading = false;

  int get _count => widget.document.pages.length;

  bool get _capped =>
      _searched < _count &&
      (_searched >= _maxSearchPages || _characters >= _maxSearchCharacters);

  bool get _done =>
      _searched >= _count || _capped || _matches.length >= maxFindMatches;

  @override
  void didUpdateWidget(_PagesText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.finding && !widget.finding) {
      _run++;
      _reading = false;
      _reset('');
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<List<String>> _textOf(int index) =>
      _texts.putIfAbsent(index, () async {
        final page = widget.document.pages[index];
        try {
          return _ready[index] = reflowText(
            (await page.loadText())?.fullText ?? '',
          );
        } on Object {
          return _ready[index] = const [];
        }
      });

  void _reset(String term) {
    _term = term;
    _matches.clear();
    _current = 0;
    _searched = 0;
    _characters = 0;
  }

  /// Adds the matches of the next page, whose text must have been read.
  void _searchNextPage() {
    final paragraphs = _ready[_searched]!;
    for (var i = 0; i < paragraphs.length; i++) {
      _characters += paragraphs[i].length;
      for (final start in matchStarts(paragraphs[i], _term)) {
        if (_matches.length >= maxFindMatches) break;
        _matches.add((page: _searched, paragraph: i, start: start));
      }
    }
    _searched++;
  }

  void _search(String query) {
    setState(() {
      _reset(query.trim().isEmpty ? '' : query.toLowerCase());
      if (_term.isEmpty) return;
      while (!_done && _ready.containsKey(_searched)) {
        _searchNextPage();
      }
    });
    if (_matches.isNotEmpty) _show(0);
    if (_term.isNotEmpty) _read();
  }

  /// Reads the pages not read yet, one at a time, searching each as it comes.
  Future<void> _read() async {
    if (_reading) return;
    _reading = true;
    final run = _run;
    while (_term.isNotEmpty && !_done) {
      await _textOf(_searched);
      if (!mounted || run != _run) return;
      // The words may have changed, or been cleared, while the page was read.
      if (_term.isEmpty || _done || !_ready.containsKey(_searched)) continue;
      final found = _matches.isNotEmpty;
      setState(_searchNextPage);
      if (!found && _matches.isNotEmpty) _show(0);
    }
    _reading = false;
  }

  void _show(int index) {
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() {
      _current = index % _matches.length;
      final page = _matches[_current].page;
      _anchor = page;
      if (page < _from) _from = page;
    });
    final match = _matches[_current];
    final length = _term.length;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final paragraph = _target.currentContext;
      if (!mounted || paragraph == null) return;
      Scrollable.ensureVisible(paragraph);
      revealMatch(paragraph, _scroll, match.start, match.start + length);
    });
  }

  String get _status {
    if (_term.isEmpty) return '';
    if (_matches.isEmpty) return _done ? 'No matches' : 'Searching…';
    final more = _matches.length >= maxFindMatches || !_done ? '+' : '';
    return '${_current + 1} of ${_matches.length}$more';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final base = theme.textTheme.bodyLarge!;
    // The button to the earlier pages sits above the first page shown: in the
    // list from the anchor when that is the first page, else at the far top.
    final earlier = _from > 0 ? 1 : 0;
    final atAnchor = _anchor == _from ? earlier : 0;
    final list = CustomScrollView(
      key: const PageStorageKey('pdf-reader'),
      controller: _scroll,
      center: _center,
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(20, _anchor > _from ? 12 : 0, 20, 0),
          sliver: SliverList.builder(
            itemCount: _anchor == _from ? 0 : _anchor - _from + earlier,
            itemBuilder: (context, position) => position < _anchor - _from
                ? _page(context, theme, base, _anchor - 1 - position)
                : _earlierButton(),
          ),
        ),
        SliverPadding(
          key: _center,
          padding: EdgeInsets.fromLTRB(20, _anchor == _from ? 12 : 0, 20, 48),
          sliver: SliverList.builder(
            itemCount: _count - _anchor + atAnchor,
            itemBuilder: (context, position) => position < atAnchor
                ? _earlierButton()
                : _page(context, theme, base, _anchor + position - atAnchor),
          ),
        ),
      ],
    );
    return Column(
      children: [
        if (widget.finding) ...[
          ReaderFindBar(
            status: _status,
            onChanged: _search,
            onPrevious: _matches.isEmpty
                ? null
                : () => _show(_current - 1 + _matches.length),
            onNext: _matches.isEmpty ? null : () => _show(_current + 1),
            onClose: widget.onCloseFind,
          ),
          if (_term.isNotEmpty && !_done)
            LinearProgressIndicator(
              value: _searched / _count,
              semanticsLabel: 'Reading the pages',
            ),
          if (_term.isNotEmpty && _capped)
            Text(
              'Only the first $_searched pages were searched.',
              style: theme.textTheme.labelSmall,
            ),
        ],
        Expanded(child: list),
      ],
    );
  }

  Widget _earlierButton() => Align(
    alignment: Alignment.centerLeft,
    child: TextButton.icon(
      onPressed: () {
        if (_scroll.hasClients) _scroll.jumpTo(0);
        setState(() => _from = _anchor = 0);
      },
      icon: const Icon(Icons.keyboard_arrow_up),
      label: Text('Show earlier pages (1–$_from)'),
    ),
  );

  Widget _page(
    BuildContext context,
    ThemeData theme,
    TextStyle base,
    int index,
  ) {
    final ready = _ready[index];
    return Center(
      key: ValueKey(index),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 12, bottom: 8),
              child: Text(
                'Page ${index + 1} of $_count',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: theme.colorScheme.primary,
                ),
              ),
            ),
            if (ready != null)
              _paragraphs(theme, base, index, ready)
            else
              FutureBuilder<List<String>>(
                future: _textOf(index),
                builder: (context, snapshot) {
                  if (snapshot.connectionState != ConnectionState.done) {
                    return const Padding(
                      padding: EdgeInsets.symmetric(vertical: 8),
                      child: LinearProgressIndicator(),
                    );
                  }
                  return _paragraphs(
                    theme,
                    base,
                    index,
                    snapshot.data ?? const [],
                  );
                },
              ),
            const Divider(),
          ],
        ),
      ),
    );
  }

  Widget _paragraphs(
    ThemeData theme,
    TextStyle base,
    int page,
    List<String> paragraphs,
  ) {
    if (paragraphs.isEmpty) {
      return Text(
        'No text on this page. It may be a scan or a picture.',
        style: base.copyWith(
          fontStyle: FontStyle.italic,
          color: theme.colorScheme.onSurfaceVariant,
        ),
      );
    }
    final match = _matches.isEmpty ? null : _matches[_current];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < paragraphs.length; i++)
          Padding(
            key: match?.page == page && match?.paragraph == i ? _target : null,
            padding: const EdgeInsets.only(bottom: 12),
            child: SelectableText.rich(
              TextSpan(
                children: matchSpans(
                  paragraphs[i],
                  _term,
                  match?.page == page && match?.paragraph == i
                      ? match!.start
                      : null,
                  theme.colorScheme,
                ),
              ),
              style: base.copyWith(
                fontSize: (base.fontSize ?? 16) * widget.scale,
                height: 1.5,
              ),
            ),
          ),
      ],
    );
  }
}
