import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import 'highlighted_text.dart';

/// Search within the text of a Reader view.

/// The most matches a search keeps, so a one-letter search stays quick.
const maxFindMatches = 2000;

/// Where [term] (lower case) starts in [text], ignoring case. Matches do not
/// overlap, the same way `highlightSpans` marks them.
Iterable<int> matchStarts(String text, String term) sync* {
  if (term.isEmpty) return;
  final lower = text.toLowerCase();
  var from = 0;
  while (true) {
    final at = lower.indexOf(term, from);
    if (at < 0) return;
    yield at;
    from = at + term.length;
  }
}

/// [text] with every match of [term] marked, and the one starting at
/// [current] marked more strongly.
List<TextSpan> matchSpans(
  String text,
  String term,
  int? current,
  ColorScheme colors,
) {
  final terms = [if (term.isNotEmpty) term];
  final mark = TextStyle(
    backgroundColor: colors.primary.withValues(alpha: 0.24),
  );
  if (current == null || current + term.length > text.length) {
    return highlightSpans(text, terms, mark);
  }
  final end = current + term.length;
  return [
    ...highlightSpans(text.substring(0, current), terms, mark),
    TextSpan(
      text: text.substring(current, end),
      style: TextStyle(
        color: colors.onPrimary,
        backgroundColor: colors.primary,
      ),
    ),
    ...highlightSpans(text.substring(end), terms, mark),
  ];
}

/// Scrolls so that the characters [start] to [end] of the selectable text
/// under [paragraph] are in view, even far down a long paragraph.
void revealMatch(
  BuildContext paragraph,
  ScrollController scroll,
  int start,
  int end,
) {
  RenderEditable? editable;
  void visit(Element element) {
    if (editable != null) return;
    final render = element.renderObject;
    if (render is RenderEditable) {
      editable = render;
    } else {
      element.visitChildren(visit);
    }
  }

  visit(paragraph as Element);
  final text = editable;
  if (text == null || !scroll.hasClients) return;
  final boxes = text.getBoxesForSelection(
    TextSelection(baseOffset: start, extentOffset: end),
  );
  final viewport = RenderAbstractViewport.maybeOf(text);
  if (boxes.isEmpty || viewport == null) return;
  final target = viewport
      .getOffsetToReveal(text, 0.25, rect: boxes.first.toRect())
      .offset;
  final position = scroll.position;
  scroll.jumpTo(
    target.clamp(position.minScrollExtent, position.maxScrollExtent),
  );
}

/// The search field with the match count, previous, next and close.
class ReaderFindBar extends StatefulWidget {
  const ReaderFindBar({
    super.key,
    required this.status,
    required this.onChanged,
    required this.onPrevious,
    required this.onNext,
    required this.onClose,
  });

  /// "3 of 12", "No matches", or empty before anything is typed.
  final String status;
  final ValueChanged<String> onChanged;

  /// Null when there is no match to move to.
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;
  final VoidCallback onClose;

  @override
  State<ReaderFindBar> createState() => _ReaderFindBarState();
}

class _ReaderFindBarState extends State<ReaderFindBar> {
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    // Autofocus gives way to whatever already holds the focus.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Back closes the search, not the document.
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) widget.onClose();
      },
      child: Padding(
        padding: const EdgeInsets.only(left: 16, right: 4),
        child: Row(
          children: [
            Expanded(
              child: TextField(
                focusNode: _focus,
                textInputAction: TextInputAction.search,
                decoration: const InputDecoration(
                  hintText: 'Find in text',
                  border: InputBorder.none,
                ),
                onChanged: widget.onChanged,
                // Keeps the keyboard up so Enter steps through the matches.
                onEditingComplete: () => widget.onNext?.call(),
              ),
            ),
            Semantics(
              liveRegion: true,
              child: Text(
                widget.status,
                style: Theme.of(context).textTheme.labelMedium,
              ),
            ),
            IconButton(
              tooltip: 'Previous match',
              onPressed: widget.onPrevious,
              icon: const Icon(Icons.expand_less),
            ),
            IconButton(
              tooltip: 'Next match',
              onPressed: widget.onNext,
              icon: const Icon(Icons.expand_more),
            ),
            IconButton(
              tooltip: 'Close find',
              onPressed: widget.onClose,
              icon: const Icon(Icons.close),
            ),
          ],
        ),
      ),
    );
  }
}
