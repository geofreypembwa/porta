import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../shared/reader_find.dart';
import '../documents/document_services.dart';
import '../viewers/viewer_chrome.dart';
import 'office_text.dart';

/// The Word Reader view: the text only, reflowed at the reader's text size,
/// with find and a list of headings.
class WordReaderView extends StatefulWidget {
  const WordReaderView({
    super.key,
    required this.paragraphs,
    this.topInset = 0,
    this.onFinding,
  });

  /// Null while the text is still being read.
  final List<WordParagraph>? paragraphs;

  /// The height covered at the top by bars laid over the view.
  final double topInset;

  /// Told when the find bar opens and closes.
  final ValueChanged<bool>? onFinding;

  @override
  State<WordReaderView> createState() => _WordReaderViewState();
}

class _WordReaderViewState extends State<WordReaderView> {
  static const _center = ValueKey('word-reader-center');
  static const _anchorId = 'word-reader-anchor';
  static const _buttonsHeight = 48.0;

  final _scroll = ScrollController();
  final _target = GlobalKey();

  /// The paragraph the list is laid out from. Jumping moves this, because a
  /// lazy list cannot scroll to a paragraph whose position it does not know.
  int? _anchor;
  bool _finding = false;
  String _term = '';
  List<({int paragraph, int start})> _matches = const [];
  int _current = 0;

  @override
  void dispose() {
    final onFinding = widget.onFinding;
    if (_finding && onFinding != null) {
      // The parent cannot be rebuilt while this view is being removed.
      WidgetsBinding.instance.addPostFrameCallback((_) => onFinding(false));
    }
    _scroll.dispose();
    super.dispose();
  }

  void _jumpTo(int paragraph) {
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() => _anchor = paragraph);
    PageStorage.maybeOf(context)
        ?.writeState(context, paragraph, identifier: _anchorId);
  }

  void _search(String query) {
    final term = query.trim().isEmpty ? '' : query.toLowerCase();
    final paragraphs = widget.paragraphs ?? const [];
    final matches = <({int paragraph, int start})>[];
    for (var i = 0; i < paragraphs.length; i++) {
      for (final start in matchStarts(paragraphs[i].text, term)) {
        matches.add((paragraph: i, start: start));
        if (matches.length >= maxFindMatches) break;
      }
      if (matches.length >= maxFindMatches) break;
    }
    setState(() {
      _term = term;
      _matches = matches;
      _current = 0;
    });
    if (matches.isNotEmpty) _show(0);
  }

  void _show(int index) {
    setState(() => _current = index % _matches.length);
    final match = _matches[_current];
    _jumpTo(match.paragraph);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final paragraph = _target.currentContext;
      if (!mounted || paragraph == null) return;
      final prefix = _prefix(widget.paragraphs![match.paragraph]).length;
      revealMatch(
        paragraph,
        _scroll,
        prefix + match.start,
        prefix + match.start + _term.length,
      );
    });
  }

  void _setFinding(bool finding) {
    setState(() {
      _finding = finding;
      _term = '';
      _matches = const [];
    });
    widget.onFinding?.call(finding);
  }

  String get _status {
    if (_term.isEmpty) return '';
    if (_matches.isEmpty) return 'No matches';
    final more = _matches.length >= maxFindMatches ? '+' : '';
    return '${_current + 1} of ${_matches.length}$more';
  }

  Future<void> _showContents() async {
    final paragraphs = widget.paragraphs!;
    final headings = [
      for (var i = 0; i < paragraphs.length; i++)
        if (paragraphs[i].heading > 0) i,
    ];
    final chosen = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (context) => ListView.builder(
        padding: const EdgeInsets.only(bottom: 24),
        itemCount: headings.length,
        itemBuilder: (context, position) {
          final paragraph = paragraphs[headings[position]];
          return ListTile(
            contentPadding: EdgeInsets.only(
              left: 8.0 + 16 * paragraph.heading,
              right: 16,
            ),
            title: Text(
              paragraph.text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            onTap: () => Navigator.of(context).pop(headings[position]),
          );
        },
      ),
    );
    if (mounted && chosen != null) _jumpTo(chosen);
  }

  @override
  Widget build(BuildContext context) {
    final paragraphs = widget.paragraphs;
    if (paragraphs == null) {
      return const ViewerStatus.loading('Reading the text…');
    }
    if (paragraphs.isEmpty) {
      return const ViewerStatus.error(
        'No text could be read from this document.',
      );
    }
    final store = DocumentScope.read(context)?.store;
    // With the find bar open the list starts below it. Otherwise the list
    // runs under the bars, and only its first line is kept clear of them.
    final covered = _finding ? 0.0 : widget.topInset + _buttonsHeight;
    final list = store == null
        ? _list(paragraphs, 1, covered)
        : ListenableBuilder(
            listenable: store,
            builder: (context, _) =>
                _list(paragraphs, store.readerScale, covered),
          );
    return Stack(
      children: [
        Positioned.fill(
          child: Column(
            children: [
              if (_finding) ...[
                SizedBox(height: widget.topInset),
                ReaderFindBar(
                  status: _status,
                  onChanged: _search,
                  onPrevious: _matches.isEmpty
                      ? null
                      : () => _show(_current - 1 + _matches.length),
                  onNext: _matches.isEmpty ? null : () => _show(_current + 1),
                  onClose: () => _setFinding(false),
                ),
              ],
              Expanded(child: list),
            ],
          ),
        ),
        if (!_finding)
          Positioned(
            top: widget.topInset,
            right: 4,
            height: _buttonsHeight,
            child: Material(
              color: Theme.of(context).colorScheme.surface
                  .withValues(alpha: 0.92),
              shape: const StadiumBorder(),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: 'Find in text',
                    onPressed: () => _setFinding(true),
                    icon: const Icon(Icons.search),
                  ),
                  IconButton(
                    tooltip: 'Contents',
                    onPressed: paragraphs.any((p) => p.heading > 0)
                        ? _showContents
                        : null,
                    icon: const Icon(Icons.toc),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _list(List<WordParagraph> paragraphs, double scale, double covered) {
    final stored = PageStorage.maybeOf(context)
        ?.readState(context, identifier: _anchorId);
    final anchor = (_anchor ??= stored is int ? stored : 0).clamp(
      0,
      paragraphs.length - 1,
    );
    return LayoutBuilder(
      builder: (context, constraints) => CustomScrollView(
        key: const PageStorageKey('word-reader'),
        controller: _scroll,
        center: _center,
        // Puts the paragraph jumped to just below whatever covers the top.
        anchor: constraints.maxHeight > 0
            ? math.min(0.5, covered / constraints.maxHeight)
            : 0,
        slivers: [
          // Grows upwards from the anchor, so its first child is the nearest.
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              20,
              anchor > 0 ? covered + 12 : 0,
              20,
              0,
            ),
            sliver: SliverList.builder(
              itemCount: anchor,
              itemBuilder: (context, position) =>
                  _paragraph(paragraphs, anchor - 1 - position, scale),
            ),
          ),
          SliverPadding(
            key: _center,
            padding: EdgeInsets.fromLTRB(20, anchor == 0 ? 12 : 0, 20, 48),
            sliver: SliverList.builder(
              itemCount: paragraphs.length - anchor,
              itemBuilder: (context, position) =>
                  _paragraph(paragraphs, anchor + position, scale),
            ),
          ),
        ],
      ),
    );
  }

  static String _prefix(WordParagraph paragraph) =>
      paragraph.listItem ? '•  ' : '';

  Widget _paragraph(List<WordParagraph> paragraphs, int index, double scale) {
    final theme = Theme.of(context);
    final paragraph = paragraphs[index];
    final style = switch (paragraph.heading) {
      1 => theme.textTheme.headlineSmall,
      2 => theme.textTheme.titleLarge,
      3 => theme.textTheme.titleMedium,
      _ => theme.textTheme.bodyLarge,
    };
    final match = _matches.isEmpty ? null : _matches[_current];
    final current = match?.paragraph == index ? match : null;
    return Center(
      key: current == null ? null : _target,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: Padding(
          padding: EdgeInsets.only(
            top: paragraph.heading > 0 ? 12 : 0,
            bottom: 12,
          ),
          child: SelectableText.rich(
            TextSpan(
              children: [
                TextSpan(text: _prefix(paragraph)),
                ...matchSpans(
                  paragraph.text,
                  _term,
                  current?.start,
                  theme.colorScheme,
                ),
              ],
            ),
            style: style?.copyWith(
              fontSize: (style.fontSize ?? 16) * scale,
              height: 1.5,
              fontWeight: paragraph.heading > 0 ? FontWeight.w600 : null,
            ),
          ),
        ),
      ),
    );
  }
}
