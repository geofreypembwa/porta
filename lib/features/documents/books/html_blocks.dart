/// A chapter written in HTML, read into blocks. Scripts, styles, pictures and
/// addresses are left out, and nothing is followed.
library;

import 'package:html/dom.dart';
import 'package:html/parser.dart' as html;

import '../formats/markdown.dart';

/// A paragraph longer than this goes on in a new block.
const _paragraphLimit = 4000;

const _skipped = {'head', 'script', 'style', 'template', 'rt', 'rp'};

const _separate = {
  'address', 'article', 'aside', 'body', 'blockquote', 'caption', 'center', //
  'dd', 'div', 'dl', 'dt', 'figcaption', 'figure', 'footer', 'h1', 'h2', 'h3',
  'h4', 'h5', 'h6', 'header', 'hr', 'li', 'main', 'nav', 'ol', 'p', 'pre',
  'section', 'table', 'tr', 'ul',
};

final _space = RegExp(r'[ \t\r\n\f]+');

class _List {
  _List(this.ordered);
  final bool ordered;
  int count = 0;
}

List<Block> htmlBlocks(String source) {
  final blocks = <Block>[];
  var runs = <Run>[];
  var length = 0;
  var heading = 0;
  var quote = 0;
  var preformatted = 0;
  var bold = 0;
  var italic = 0;
  var code = 0;
  var strike = 0;
  var link = 0;
  var items = 0;
  var marker = '';
  final lists = <_List>[];

  void flush() {
    final text = runs.map((run) => run.text).join();
    final pending = runs;
    runs = [];
    length = 0;
    if (text.trim().isEmpty) return;
    if (preformatted > 0) {
      blocks.add(Block(BlockKind.code, text: text, quote: quote));
      return;
    }
    // Spaces and line ends left at the two ends are not drawn.
    pending.first = _copy(pending.first, pending.first.text.trimLeft());
    pending.last = _copy(pending.last, pending.last.text.trimRight());
    if (heading > 0) {
      blocks.add(
        Block(BlockKind.heading, runs: pending, level: heading, quote: quote),
      );
    } else if (items > 0) {
      blocks.add(
        Block(
          BlockKind.item,
          runs: pending,
          level: (lists.length - 1).clamp(0, 8),
          marker: marker,
          quote: quote,
        ),
      );
      marker = '';
    } else {
      blocks.add(Block(BlockKind.paragraph, runs: pending, quote: quote));
    }
  }

  void write(String text) {
    var at = 0;
    while (at < text.length) {
      if (length >= _paragraphLimit) flush();
      var end = at + _paragraphLimit - length;
      if (end >= text.length) {
        end = text.length;
      } else {
        final space = text.lastIndexOf(' ', end);
        if (space > at) end = space + 1;
      }
      runs.add(
        Run(
          text.substring(at, end),
          bold: bold > 0,
          italic: italic > 0,
          code: code > 0,
          strike: strike > 0,
          link: link > 0,
        ),
      );
      length += end - at;
      at = end;
    }
  }

  // Walked with a list of its own, so that a deeply nested file is only slow
  // to read and cannot run the program out of stack.
  final pending = <(Node, bool)>[(html.parse(source), false)];
  while (pending.isNotEmpty) {
    final (node, leaving) = pending.removeLast();
    if (node is Text) {
      if (preformatted > 0) {
        write(node.data);
      } else {
        var text = node.data.replaceAll(_space, ' ');
        if (runs.isEmpty ||
            runs.last.text.endsWith(' ') ||
            runs.last.text.endsWith('\n')) {
          text = text.trimLeft();
        }
        if (text.isNotEmpty) write(text);
      }
      continue;
    }
    final tag = node is Element ? node.localName ?? '' : '';
    if (_skipped.contains(tag)) continue;
    final step = leaving ? -1 : 1;
    if (_separate.contains(tag)) flush();
    switch (tag) {
      case 'h1' || 'h2' || 'h3' || 'h4' || 'h5' || 'h6':
        heading = leaving ? 0 : int.parse(tag[1]);
      case 'blockquote':
        quote = (quote + step).clamp(0, 8);
      case 'pre':
        preformatted += step;
      case 'ul' || 'ol':
        if (leaving) {
          if (lists.isNotEmpty) lists.removeLast();
        } else {
          lists.add(_List(tag == 'ol'));
        }
      case 'li':
        items += step;
        if (!leaving) {
          final list = lists.lastOrNull;
          marker = list != null && list.ordered ? '${++list.count}.' : '•';
        }
      case 'b' || 'strong':
        bold += step;
      case 'i' || 'em' || 'cite' || 'dfn' || 'var':
        italic += step;
      case 'code' || 'kbd' || 'samp' || 'tt':
        code += step;
      case 's' || 'strike' || 'del':
        strike += step;
      case 'a' when (node as Element).attributes.containsKey('href'):
        link += step;
      case 'br' when !leaving:
        write('\n');
      case 'hr' when !leaving:
        blocks.add(const Block(BlockKind.rule));
      case 'td' || 'th' when !leaving && runs.isNotEmpty:
        write(' | ');
      case 'img' when !leaving:
        final words = (node as Element).attributes['alt']?.trim() ?? '';
        if (words.isNotEmpty) write('[Picture: $words] ');
    }
    if (leaving) continue;
    pending.add((node, true));
    for (var i = node.nodes.length - 1; i >= 0; i--) {
      pending.add((node.nodes[i], false));
    }
  }
  flush();
  return blocks;
}

Run _copy(Run run, String text) => Run(
  text,
  bold: run.bold,
  italic: run.italic,
  code: run.code,
  strike: run.strike,
  link: run.link,
);
