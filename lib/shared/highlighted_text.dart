import 'package:material_ui/material_ui.dart';

/// Splits [text] into spans, marking every place one of [terms] appears
/// (ignoring case). Overlapping and touching matches merge into one mark.
///
/// [terms] are expected in lower case, as `searchTerms` returns them. When
/// lower-casing changes the text's length (a few scripts do that) the text is
/// returned unmarked rather than marked in the wrong place.
List<TextSpan> highlightSpans(
  String text,
  List<String> terms,
  TextStyle highlight,
) {
  if (text.isEmpty || terms.isEmpty) return [TextSpan(text: text)];
  final lower = text.toLowerCase();
  if (lower.length != text.length) return [TextSpan(text: text)];
  final marked = List<bool>.filled(text.length, false);
  var any = false;
  for (final term in terms) {
    if (term.isEmpty) continue;
    var from = 0;
    while (true) {
      final at = lower.indexOf(term, from);
      if (at < 0) break;
      for (var i = at; i < at + term.length; i++) {
        marked[i] = true;
      }
      any = true;
      from = at + term.length;
    }
  }
  if (!any) return [TextSpan(text: text)];
  final spans = <TextSpan>[];
  var start = 0;
  for (var i = 1; i <= text.length; i++) {
    if (i == text.length || marked[i] != marked[start]) {
      spans.add(
        TextSpan(
          text: text.substring(start, i),
          style: marked[start] ? highlight : null,
        ),
      );
      start = i;
    }
  }
  return spans;
}

/// A line of text with the words a person searched for marked in it.
class HighlightedText extends StatelessWidget {
  const HighlightedText(
    this.text, {
    super.key,
    this.terms = const [],
    this.style,
    this.maxLines = 1,
    this.overflow = TextOverflow.ellipsis,
  });

  final String text;

  /// Lower-case search words; none means the text is shown as it is.
  final List<String> terms;
  final TextStyle? style;
  final int maxLines;
  final TextOverflow overflow;

  @override
  Widget build(BuildContext context) {
    if (terms.isEmpty) {
      return Text(text, style: style, maxLines: maxLines, overflow: overflow);
    }
    final colors = Theme.of(context).colorScheme;
    return Text.rich(
      TextSpan(
        children: highlightSpans(
          text,
          terms,
          TextStyle(
            fontWeight: FontWeight.w700,
            color: colors.primary,
            backgroundColor: colors.primary.withValues(alpha: 0.14),
          ),
        ),
      ),
      style: style,
      maxLines: maxLines,
      overflow: overflow,
    );
  }
}
