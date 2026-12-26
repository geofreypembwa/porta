import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'code_colours.dart';
import 'document_content.dart';
import '../../shared/messages.dart';

/// Puts the whole of [text] on the clipboard, and says so.
Future<void> copyWholeText(BuildContext context, String text) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  try {
    await Clipboard.setData(ClipboardData(text: text));
    messenger?.say('Copied the whole text.');
  } on PlatformException {
    // Android refuses a clipboard of more than about a megabyte.
    messenger?.say('This text is too long to copy at once.');
  }
}

/// Lets the screen around a [TextDocumentView] jump to a line.
class TextReaderController {
  _TextDocumentViewState? _state;
  int? _waiting;

  /// Before the view exists, the line is kept until it does.
  void goToLine(int line) {
    final state = _state;
    if (state == null) {
      _waiting = line;
    } else {
      state._goToLine(line);
    }
  }
}

class TextDocumentView extends StatefulWidget {
  const TextDocumentView({
    super.key,
    required this.content,
    required this.textSize,
    required this.wrap,
    required this.showSearch,
    required this.monospace,
    this.controller,
    this.onLine,
    this.topInset = 0,
  });

  final DocumentContent content;
  final double textSize;
  final bool wrap;
  final bool showSearch;
  final bool monospace;
  final TextReaderController? controller;

  /// The zero-based line at the top of the view, reported when scrolling
  /// stops.
  final ValueChanged<int>? onLine;

  /// Room at the top that a bar lies over.
  final double topInset;

  @override
  State<TextDocumentView> createState() => _TextDocumentViewState();
}

class _TextDocumentViewState extends State<TextDocumentView> {
  static const _padding = 16.0;
  static const _matchLimit = 10000;
  final _vertical = ScrollController();
  final _horizontal = ScrollController();
  final _searchFocus = FocusNode();
  List<RegExpMatch> _matches = const [];
  int _active = 0;
  double _viewportWidth = 0;
  bool _moreMatches = false;
  bool _searched = false;

  /// A long file, or one with very long lines, is laid out a piece at a time.
  static const _wholeLimit = 64 * 1024;
  List<({int start, int end})>? _pieces;
  List<int> _firstLines = const [];
  int _center = 0;
  final _centerKey = GlobalKey();
  final _viewKey = GlobalKey();
  final _pieceKeys = <int, GlobalKey>{};
  final _selection = GlobalKey<SelectionAreaState>();

  /// In a file drawn in pieces only what is near the screen can be selected,
  /// so "all" means copying the file's text, not selecting it.
  void _copyAll() {
    final region = _selection.currentState?.selectableRegion;
    region?.clearSelection();
    region?.hideToolbar();
    unawaited(copyWholeText(context, widget.content.text));
  }

  void _cut() {
    final text = widget.content.text;
    var longest = 0;
    var at = 0;
    while (at < text.length && longest <= 4000) {
      final found = text.indexOf('\n', at);
      final end = found < 0 ? text.length : found;
      longest = math.max(longest, end - at);
      at = end + 1;
    }
    _center = 0;
    if (text.length <= _wholeLimit && longest <= 4000) {
      _pieces = null;
      return;
    }
    final pieces = textPieces(text);
    var line = 0;
    var from = 0;
    _firstLines = [
      for (final piece in pieces)
        () {
          line += '\n'.allMatches(text.substring(from, piece.start)).length;
          from = piece.start;
          return line;
        }(),
    ];
    _pieces = pieces;
  }

  int _pieceAt(int offset) {
    final pieces = _pieces!;
    var low = 0;
    var high = pieces.length - 1;
    while (low < high) {
      final middle = (low + high + 1) ~/ 2;
      if (pieces[middle].start <= offset) {
        low = middle;
      } else {
        high = middle - 1;
      }
    }
    return low;
  }

  double _topPadding(int piece) =>
      piece == 0 ? _padding + (widget.showSearch ? 0 : widget.topInset) : 0;

  TextPainter _piecePainter(int index) {
    final piece = _pieces![index];
    return _painter(
      TextSpan(
        text: widget.content.text.substring(piece.start, piece.end),
        style: _style,
      ),
    )..layout(maxWidth: widget.wrap ? _viewportWidth : double.infinity);
  }

  /// Puts the line holding [offset] just below the bar. The piece it is in
  /// becomes the one the list is built around, so nothing before it has to be
  /// laid out.
  void _showPieceAt(int offset) {
    final index = _pieceAt(offset);
    setState(() => _center = index);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_vertical.hasClients) return;
      final painter = _piecePainter(index);
      final caret = painter.getOffsetForCaret(
        TextPosition(offset: offset - _pieces![index].start),
        Rect.zero,
      );
      painter.dispose();
      final inset = widget.showSearch ? 0.0 : widget.topInset;
      final position = _vertical.position;
      _vertical.jumpTo(
        (offset == 0 ? 0.0 : caret.dy + _topPadding(index) - inset).clamp(
          position.minScrollExtent,
          math.max(position.minScrollExtent, position.maxScrollExtent),
        ),
      );
      if (!widget.wrap && _horizontal.hasClients) {
        _horizontal.jumpTo(
          (caret.dx - _padding).clamp(
            0.0,
            _horizontal.position.maxScrollExtent,
          ),
        );
      }
      // The jump may not move anything, so a frame is asked for.
      WidgetsBinding.instance
        ..addPostFrameCallback((_) {
          if (mounted) _report();
        })
        ..ensureVisualUpdate();
    });
  }

  /// The line at the top of what the bar leaves to be seen.
  int? _pieceLine() {
    final view = _viewKey.currentContext?.findRenderObject();
    if (view is! RenderBox) return null;
    final y = (widget.showSearch ? 0.0 : widget.topInset) + 1;
    for (final MapEntry(key: index, value: key) in _pieceKeys.entries) {
      final box = key.currentContext?.findRenderObject();
      if (box is! RenderBox || !box.attached) continue;
      final top = box.localToGlobal(Offset.zero, ancestor: view).dy;
      if (y < top || y >= top + box.size.height) continue;
      final painter = _piecePainter(index);
      final offset = painter.getPositionForOffset(Offset(0, y - top)).offset;
      painter.dispose();
      final start = _pieces![index].start;
      return _firstLines[index] +
          '\n'
              .allMatches(widget.content.text.substring(start, start + offset))
              .length;
    }
    return null;
  }

  TextPainter? _layout;
  double _layoutWidth = -1;
  TextScaler? _layoutScaler;
  DocumentContent? _layoutContent;

  @override
  void initState() {
    super.initState();
    widget.controller?._state = this;
    _cut();
    final line = widget.controller?._waiting;
    if (line != null) {
      widget.controller?._waiting = null;
      _goToLine(line);
    }
  }

  /// A layout of the whole text, kept until the width, text scale, content or
  /// style changes, to map between lines, match offsets, and scroll offsets.
  TextPainter _measure() {
    final width = widget.wrap ? _viewportWidth : double.infinity;
    final scaler = MediaQuery.textScalerOf(context);
    final cached = _layout;
    if (cached != null &&
        _layoutWidth == width &&
        _layoutScaler == scaler &&
        identical(_layoutContent, widget.content)) {
      return cached;
    }
    cached?.dispose();
    final painter = _painter(TextSpan(text: widget.content.text, style: _style))
      ..layout(maxWidth: width);
    _layout = painter;
    _layoutWidth = width;
    _layoutScaler = scaler;
    _layoutContent = widget.content;
    return painter;
  }

  void _forgetLayout() {
    _layout?.dispose();
    _layout = null;
  }

  void _goToLine(int line) {
    final text = widget.content.text;
    var offset = 0;
    for (var current = 0; current < line; current++) {
      final next = text.indexOf('\n', offset);
      if (next < 0) break;
      offset = next + 1;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _pieces != null) {
        _showPieceAt(offset);
        return;
      }
      if (!mounted || !_vertical.hasClients) return;
      final caret = _measure().getOffsetForCaret(
        TextPosition(offset: offset),
        Rect.zero,
      );
      // Where [_report] reads from, so the line asked for is the line saved.
      _vertical.jumpTo(
        (offset == 0 ? 0.0 : caret.dy + _padding).clamp(
          0.0,
          _vertical.position.maxScrollExtent,
        ),
      );
      _report();
    });
    // Nothing else may be about to draw.
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _report() {
    final onLine = widget.onLine;
    if (onLine == null || !_vertical.hasClients) return;
    if (_pieces != null) {
      final line = _pieceLine();
      if (line != null) onLine(line);
      return;
    }
    final position = _measure().getPositionForOffset(
      Offset(0, math.max(0, _vertical.offset - _padding) + 1),
    );
    final text = widget.content.text;
    final end = math.min(position.offset, text.length);
    onLine('\n'.allMatches(text.substring(0, end)).length);
  }

  @override
  void didUpdateWidget(covariant TextDocumentView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller?._state = null;
      widget.controller?._state = this;
    }
    if (!identical(oldWidget.content, widget.content)) _cut();
    if (oldWidget.textSize != widget.textSize ||
        oldWidget.wrap != widget.wrap ||
        oldWidget.monospace != widget.monospace) {
      _forgetLayout();
    }
    // Autofocus gives way to the text, which may hold the focus.
    if (widget.showSearch && !oldWidget.showSearch) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.showSearch) _searchFocus.requestFocus();
      });
    }
    if (!widget.showSearch && oldWidget.showSearch) {
      _matches = const [];
      _moreMatches = false;
      _searched = false;
    }
  }

  @override
  void dispose() {
    _searchFocus.dispose();
    if (widget.controller?._state == this) widget.controller?._state = null;
    _forgetLayout();
    _vertical.dispose();
    _horizontal.dispose();
    super.dispose();
  }

  TextStyle get _style => TextStyle(
    fontSize: widget.textSize,
    fontFamily: widget.monospace ? 'monospace' : null,
    height: 1.5,
    color: Theme.of(context).colorScheme.onSurface,
  );

  void _search(String query) {
    final found = query.isEmpty
        ? const <RegExpMatch>[]
        : RegExp(
            RegExp.escape(query),
            caseSensitive: false,
          ).allMatches(widget.content.text).take(_matchLimit + 1).toList();
    setState(() {
      _moreMatches = found.length > _matchLimit;
      _matches = _moreMatches ? found.sublist(0, _matchLimit) : found;
      _active = 0;
      _searched = query.isNotEmpty;
    });
    _revealMatch();
  }

  void _move(int delta) {
    if (_matches.isEmpty) return;
    setState(() => _active = (_active + delta) % _matches.length);
    _revealMatch();
  }

  TextPainter _painter(TextSpan span) => TextPainter(
    text: span,
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
  );

  void _revealMatch() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _matches.isEmpty || !_vertical.hasClients) return;
      final match = _matches[_active];
      if (_pieces != null) {
        _showPieceAt(match.start);
        return;
      }
      final offset = _measure().getOffsetForCaret(
        TextPosition(offset: match.start),
        Rect.zero,
      );
      _vertical.jumpTo(
        (offset.dy - _padding).clamp(0.0, _vertical.position.maxScrollExtent),
      );
      if (!widget.wrap && _horizontal.hasClients) {
        _horizontal.jumpTo(
          (offset.dx - _padding).clamp(
            0.0,
            _horizontal.position.maxScrollExtent,
          ),
        );
      }
    });
  }

  /// The text from [from] to [to], coloured, with the found match marked.
  TextSpan _styledText([int from = 0, int? to]) {
    final source = widget.content.text;
    final active = _matches.isEmpty ? null : _matches[_active];
    final colors = Theme.of(context).colorScheme;
    final brightness = Theme.of(context).brightness;
    final spans = <TextSpan>[];

    void append(int start, int end, Color? tokenColor) {
      if (start >= end) return;
      final style = TextStyle(color: tokenColor);
      if (active == null || active.start >= end || active.end <= start) {
        spans.add(TextSpan(text: source.substring(start, end), style: style));
        return;
      }
      final left = math.max(start, active.start);
      final right = math.min(end, active.end);
      spans.addAll([
        if (left > start)
          TextSpan(text: source.substring(start, left), style: style),
        TextSpan(
          text: source.substring(left, right),
          style: style.copyWith(
            backgroundColor: colors.tertiaryContainer,
            color: colors.onTertiaryContainer,
          ),
        ),
        if (end > right)
          TextSpan(text: source.substring(right, end), style: style),
      ]);
    }

    final end = to ?? source.length;
    final tokens = widget.content.tokens;
    // The first token that reaches past [from].
    var low = 0;
    var high = tokens.length;
    while (low < high) {
      final middle = (low + high) ~/ 2;
      if (tokens[middle].end <= from) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    var position = from;
    for (var i = low; i < tokens.length && tokens[i].start < end; i++) {
      final token = tokens[i];
      final start = math.max(position, token.start);
      append(position, start, null);
      position = math.min(end, token.end);
      append(start, position, codeColour(token.kind, brightness));
    }
    append(position, end, null);
    return TextSpan(style: _style, children: spans);
  }

  @override
  Widget build(BuildContext context) {
    final span = _pieces == null ? _styledText() : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.showSearch)
          Padding(
            padding: EdgeInsets.only(top: widget.topInset),
            child: _searchBar(),
          ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              _viewportWidth = math.max(1, constraints.maxWidth - _padding * 2);
              if (span == null) return _pieceView();
              Widget text = SelectableText.rich(span);
              if (!widget.wrap) {
                final width = math.max(
                  _viewportWidth,
                  _measure().width.ceilToDouble() + 1,
                );
                text = SingleChildScrollView(
                  controller: _horizontal,
                  scrollDirection: Axis.horizontal,
                  child: SizedBox(width: width, child: text),
                );
              }
              return NotificationListener<ScrollEndNotification>(
                onNotification: (notification) {
                  if (notification.metrics.axis == Axis.vertical) _report();
                  return false;
                },
                child: Scrollbar(
                  controller: _vertical,
                  child: SingleChildScrollView(
                    controller: _vertical,
                    padding: EdgeInsets.fromLTRB(
                      _padding,
                      _padding + (widget.showSearch ? 0 : widget.topInset),
                      _padding,
                      _padding,
                    ),
                    child: text,
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _pieceView() {
    final pieces = _pieces!;
    Widget piece(int index) {
      final (:start, :end) = pieces[index];
      return Padding(
        padding: EdgeInsets.fromLTRB(
          _padding,
          _topPadding(index),
          _padding,
          index == pieces.length - 1 ? _padding : 0,
        ),
        child: Text.rich(
          _styledText(start, end),
          key: _pieceKeys.putIfAbsent(index, GlobalKey.new),
          softWrap: widget.wrap,
        ),
      );
    }

    Widget view = NotificationListener<ScrollEndNotification>(
      onNotification: (notification) {
        // The pieces move at the next layout, so they are read after it.
        if (notification.metrics.axis == Axis.vertical) {
          WidgetsBinding.instance
            ..addPostFrameCallback((_) {
              if (mounted) _report();
            })
            ..ensureVisualUpdate();
        }
        return false;
      },
      child: Scrollbar(
        controller: _vertical,
        child: Actions(
          actions: {
            SelectAllTextIntent: CallbackAction<SelectAllTextIntent>(
              onInvoke: (_) => _copyAll(),
            ),
          },
          child: SelectionArea(
            key: _selection,
            contextMenuBuilder: (context, region) =>
                AdaptiveTextSelectionToolbar.buttonItems(
                  anchors: region.contextMenuAnchors,
                  buttonItems: [
                    for (final item in region.contextMenuButtonItems)
                      if (item.type != ContextMenuButtonType.selectAll) item,
                    ContextMenuButtonItem(
                      label: 'Copy all',
                      onPressed: _copyAll,
                    ),
                  ],
                ),
            child: CustomScrollView(
              key: _viewKey,
              controller: _vertical,
              center: _centerKey,
              slivers: [
                SliverList.builder(
                  itemCount: _center,
                  itemBuilder: (_, index) => piece(_center - 1 - index),
                ),
                SliverList.builder(
                  key: _centerKey,
                  itemCount: pieces.length - _center,
                  itemBuilder: (_, index) => piece(_center + index),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (widget.wrap) return view;
    // Wide enough for the longest line of any piece.
    var widest = '';
    for (final (:start, :end) in pieces) {
      for (final line
          in widget.content.text.substring(start, end).split('\n')) {
        if (line.length > widest.length) widest = line;
      }
    }
    final painter = _painter(TextSpan(text: widest, style: _style))..layout();
    final width = math.max(
      _viewportWidth + _padding * 2,
      painter.width.ceilToDouble() * 1.1 + _padding * 2,
    );
    painter.dispose();
    return SingleChildScrollView(
      controller: _horizontal,
      scrollDirection: Axis.horizontal,
      child: SizedBox(width: width, child: view),
    );
  }

  Widget _searchBar() => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
    child: Column(
      children: [
        TextField(
          autofocus: true,
          focusNode: _searchFocus,
          maxLength: 128,
          decoration: const InputDecoration(
            labelText: 'Find in document',
            prefixIcon: Icon(Icons.search),
            counterText: '',
          ),
          onChanged: _search,
          onSubmitted: (_) => _move(1),
        ),
        if (_searched)
          Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              IconButton(
                tooltip: 'Previous match',
                onPressed: _matches.isEmpty ? null : () => _move(-1),
                icon: const Icon(Icons.keyboard_arrow_up),
              ),
              Text(
                _matches.isEmpty
                    ? 'No matches'
                    : '${_active + 1} of ${_matches.length}${_moreMatches ? '+' : ''}',
              ),
              IconButton(
                tooltip: 'Next match',
                onPressed: _matches.isEmpty ? null : () => _move(1),
                icon: const Icon(Icons.keyboard_arrow_down),
              ),
            ],
          ),
      ],
    ),
  );
}
