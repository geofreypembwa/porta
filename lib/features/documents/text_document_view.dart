import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'code_colours.dart';
import 'document_content.dart';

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

  TextPainter? _layout;
  double _layoutWidth = -1;
  TextScaler? _layoutScaler;
  DocumentContent? _layoutContent;

  @override
  void initState() {
    super.initState();
    widget.controller?._state = this;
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
  }

  void _report() {
    final onLine = widget.onLine;
    if (onLine == null || !_vertical.hasClients) return;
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

  TextSpan _styledText() {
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

    var position = 0;
    for (final token in widget.content.tokens) {
      append(position, token.start, null);
      final color = codeColour(token.kind, brightness);
      append(token.start, token.end, color);
      position = token.end;
    }
    append(position, source.length, null);
    return TextSpan(style: _style, children: spans);
  }

  @override
  Widget build(BuildContext context) {
    final span = _styledText();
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
