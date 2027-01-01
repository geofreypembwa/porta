/// Markdown read into blocks for PORTA to draw. A plain subset: headings,
/// paragraphs, lists, quotes, code, tables and rules, with bold, italic,
/// struck and code words. HTML stays as written; links and pictures are
/// named, never fetched or followed.
library;

enum BlockKind { paragraph, heading, item, code, table, rule }

class Run {
  const Run(
    this.text, {
    this.bold = false,
    this.italic = false,
    this.code = false,
    this.strike = false,
    this.link = false,
  });

  final String text;
  final bool bold;
  final bool italic;
  final bool code;
  final bool strike;

  /// A link's words or its address.
  final bool link;
}

class Block {
  const Block(
    this.kind, {
    this.runs = const [],
    this.level = 0,
    this.quote = 0,
    this.marker = '',
    this.text = '',
    this.rows = const [],
  });

  final BlockKind kind;
  final List<Run> runs;

  /// A heading's size (1 to 6), or how deep a list item sits (0 first).
  final int level;

  /// How many quote marks stand before it.
  final int quote;

  /// A list item's bullet, number or box.
  final String marker;

  /// The text of a code block.
  final String text;

  /// A table's rows of cells; the first row holds the headings.
  final List<List<List<Run>>> rows;
}

/// A paragraph longer than this goes on in a new block, so that none takes
/// long to lay out.
const _paragraphLimit = 4000;

/// A longer line keeps its marks instead of being searched for their ends.
const _inlineLimit = 8000;

const _rowsPerTable = 50;
const _columnLimit = 40;

final _fence = RegExp(r'^ {0,3}(`{3,}|~{3,})(.*)$');
final _heading = RegExp(r'^ {0,3}(#{1,6})(?:[ \t]+(.*))?$');
final _rule = RegExp(r'^ {0,3}([-*_])[ \t]*(?:\1[ \t]*){2,}$');
final _underline = RegExp(r'^ {0,3}(=+|-+)[ \t]*$');
final _quote = RegExp(r'^ {0,3}> ?');
final _item = RegExp(r'^([ \t]*)([-*+]|[0-9]{1,9}[.)])[ \t]+(.*)$');
final _task = RegExp(r'^\[([ xX])\][ \t]+(.*)$');
final _divider = RegExp(r'^:?-+:?$');

List<Block> parseMarkdown(String source) {
  final lines = source.split('\n');
  for (var i = 0; i < lines.length; i++) {
    if (lines[i].endsWith('\r')) {
      lines[i] = lines[i].substring(0, lines[i].length - 1);
    }
  }
  final blocks = <Block>[];

  // The paragraph or list item being gathered.
  final open = StringBuffer();
  var openKind = BlockKind.paragraph;
  var openLevel = 0;
  var openQuote = 0;
  var openMarker = '';

  void flush() {
    if (open.isNotEmpty || openKind == BlockKind.item) {
      blocks.add(
        Block(
          openKind,
          runs: parseInline(open.toString()),
          level: openLevel,
          quote: openQuote,
          marker: openMarker,
        ),
      );
    }
    open.clear();
    openKind = BlockKind.paragraph;
    openLevel = 0;
    openMarker = '';
  }

  var i = 0;
  // Front matter is shown as it is written.
  if (lines.first == '---') {
    final end = lines.indexOf('---', 1);
    if (end > 0) {
      blocks.add(Block(BlockKind.code, text: lines.sublist(1, end).join('\n')));
      i = end + 1;
    }
  }

  while (i < lines.length) {
    var line = lines[i];
    var quote = 0;
    while (quote < 8) {
      final mark = _quote.firstMatch(line);
      if (mark == null) break;
      line = line.substring(mark.end);
      quote++;
    }
    if (quote != openQuote) {
      // A quoted paragraph may go on without its mark.
      final lazy = quote == 0 && open.isNotEmpty && line.trim().isNotEmpty;
      if (!lazy) {
        flush();
        openQuote = quote;
      }
    }

    final fence = _fence.firstMatch(line);
    if (fence != null) {
      flush();
      final mark = fence[1]!;
      final code = <String>[];
      for (i++; i < lines.length; i++) {
        var inner = lines[i];
        for (var q = 0; q < quote; q++) {
          inner = inner.replaceFirst(_quote, '');
        }
        final close = inner.trim();
        if (close.length >= mark.length &&
            close.split('').every((c) => c == mark[0])) {
          break;
        }
        code.add(inner);
      }
      blocks.add(Block(BlockKind.code, text: code.join('\n'), quote: quote));
      i++;
      continue;
    }

    if (line.trim().isEmpty) {
      flush();
      i++;
      continue;
    }

    // Four spaces open a code block, except inside a paragraph or a list.
    final inList = blocks.isNotEmpty && blocks.last.kind == BlockKind.item;
    if (open.isEmpty &&
        openKind == BlockKind.paragraph &&
        !inList &&
        (line.startsWith('    ') || line.startsWith('\t'))) {
      final code = <String>[];
      while (i < lines.length &&
          (lines[i].startsWith('    ') || lines[i].startsWith('\t'))) {
        code.add(lines[i].substring(lines[i].startsWith('\t') ? 1 : 4));
        i++;
      }
      blocks.add(Block(BlockKind.code, text: code.join('\n'), quote: quote));
      continue;
    }

    final heading = _heading.firstMatch(line);
    if (heading != null) {
      flush();
      var text = (heading[2] ?? '').trimRight();
      var end = text.length;
      while (end > 0 && text[end - 1] == '#') {
        end--;
      }
      if (end == 0 || text[end - 1] == ' ') text = text.substring(0, end);
      blocks.add(
        Block(
          BlockKind.heading,
          level: heading[1]!.length,
          runs: parseInline(text.trim()),
          quote: quote,
        ),
      );
      i++;
      continue;
    }

    final under = _underline.firstMatch(line);
    if (under != null &&
        open.isNotEmpty &&
        openKind == BlockKind.paragraph &&
        openQuote == quote) {
      final text = open.toString();
      open.clear();
      blocks.add(
        Block(
          BlockKind.heading,
          level: under[1]!.startsWith('=') ? 1 : 2,
          runs: parseInline(text),
          quote: quote,
        ),
      );
      i++;
      continue;
    }

    if (_rule.hasMatch(line)) {
      flush();
      blocks.add(Block(BlockKind.rule, quote: quote));
      i++;
      continue;
    }

    if (line.contains('|') && i + 1 < lines.length) {
      final divider = _cells(lines[i + 1]);
      if (lines[i + 1].contains('|') &&
          divider.isNotEmpty &&
          divider.every(_divider.hasMatch)) {
        flush();
        final header = _row(line);
        var rows = <List<List<Run>>>[header];
        for (i += 2; i < lines.length && lines[i].contains('|'); i++) {
          rows.add(_row(lines[i]));
          // A long table is drawn in parts, each under its headings.
          if (rows.length > _rowsPerTable) {
            blocks.add(Block(BlockKind.table, rows: rows, quote: quote));
            rows = [header];
          }
        }
        if (rows.length > 1 || blocks.lastOrNull?.kind != BlockKind.table) {
          blocks.add(Block(BlockKind.table, rows: rows, quote: quote));
        }
        continue;
      }
    }

    final item = _item.firstMatch(line);
    if (item != null) {
      flush();
      openQuote = quote;
      openKind = BlockKind.item;
      openLevel = (item[1]!.replaceAll('\t', '    ').length ~/ 2).clamp(0, 8);
      var text = item[3]!;
      final task = _task.firstMatch(text);
      final bullet = item[2]!;
      if (task != null) {
        openMarker = task[1] == ' ' ? '☐' : '☑';
        text = task[2]!;
      } else {
        openMarker = bullet.length == 1 ? '•' : bullet;
      }
      open.write(text);
      i++;
      continue;
    }

    // A line that goes on; two spaces before it end keep the break.
    if (open.isNotEmpty) {
      open.write(lines[i - 1].endsWith('  ') ? '\n' : ' ');
    }
    open.write(line.trim());
    if (open.length > _paragraphLimit) flush();
    i++;
  }
  flush();
  return blocks;
}

List<String> _cells(String line) {
  var text = line.trim();
  if (text.startsWith('|')) text = text.substring(1);
  if (text.endsWith('|') && !text.endsWith(r'\|')) {
    text = text.substring(0, text.length - 1);
  }
  final cells = <String>[];
  var start = 0;
  for (var i = 0; i < text.length && cells.length < _columnLimit; i++) {
    if (text[i] == r'\') {
      i++;
    } else if (text[i] == '|') {
      cells.add(text.substring(start, i).trim());
      start = i + 1;
    }
  }
  if (cells.length < _columnLimit) cells.add(text.substring(start).trim());
  return cells;
}

List<List<Run>> _row(String line) => [
  for (final cell in _cells(line)) parseInline(cell),
];

final _word = RegExp(r'[\p{L}\p{N}]', unicode: true);
const _escapable = r'\`*_{}[]<>()#+-.!|~';

/// The words of one block, with their marks turned into [Run]s.
List<Run> parseInline(String source) {
  if (source.length > _inlineLimit) return [Run(source)];
  final runs = <Run>[];
  final text = StringBuffer();
  var bold = false;
  var italic = false;
  var strike = false;

  void flush() {
    if (text.isEmpty) return;
    runs.add(Run(text.toString(), bold: bold, italic: italic, strike: strike));
    text.clear();
  }

  bool wordAt(int index) =>
      index >= 0 && index < source.length && _word.hasMatch(source[index]);

  /// Whether [mark], found at [from], opens something that closes later.
  bool closes(String mark, int from) {
    final after = from + mark.length;
    if (after >= source.length || source[after] == ' ') return false;
    // An underline inside a word is part of the word.
    if (mark[0] == '_' && wordAt(from - 1)) return false;
    return source.indexOf(mark, after + 1) >= 0;
  }

  var i = 0;
  while (i < source.length) {
    final c = source[i];
    if (c == r'\' &&
        i + 1 < source.length &&
        _escapable.contains(source[i + 1])) {
      text.write(source[i + 1]);
      i += 2;
      continue;
    }
    if (c == '`') {
      var n = 1;
      while (i + n < source.length && source[i + n] == '`') {
        n++;
      }
      final mark = '`' * n;
      final end = source.indexOf(mark, i + n);
      if (end >= 0) {
        flush();
        runs.add(Run(source.substring(i + n, end).trim(), code: true));
        i = end + n;
      } else {
        text.write(mark);
        i += n;
      }
      continue;
    }
    final two = i + 1 < source.length ? source.substring(i, i + 2) : '';
    if (two == '**' || two == '__') {
      if (bold || closes(two, i)) {
        flush();
        bold = !bold;
        i += 2;
        continue;
      }
      text.write(two);
      i += 2;
      continue;
    }
    if (two == '~~' && (strike || closes(two, i))) {
      flush();
      strike = !strike;
      i += 2;
      continue;
    }
    if (c == '*' || c == '_') {
      final ends = italic && !(c == '_' && wordAt(i + 1));
      if (ends || (!italic && closes(c, i))) {
        flush();
        italic = !italic;
        i++;
        continue;
      }
    }
    final picture = two == '![';
    if (c == '[' || picture) {
      final open = i + (picture ? 2 : 1);
      final close = source.indexOf(']', open);
      if (close >= 0 && close + 1 < source.length && source[close + 1] == '(') {
        final end = source.indexOf(')', close + 2);
        if (end >= 0) {
          flush();
          final label = source.substring(open, close);
          final address = source.substring(close + 2, end).trim();
          if (picture) {
            runs.add(
              Run(
                '[Picture: ${label.isEmpty ? address : label}]',
                italic: true,
              ),
            );
          } else {
            runs.add(Run(label.isEmpty ? address : label, link: true));
            if (label.isNotEmpty && label != address) {
              runs.add(Run(' ($address)', italic: true));
            }
          }
          i = end + 1;
          continue;
        }
      }
    }
    if (c == '<' &&
        (source.startsWith('<http://', i) ||
            source.startsWith('<https://', i) ||
            source.startsWith('<mailto:', i))) {
      final end = source.indexOf('>', i);
      if (end >= 0) {
        flush();
        runs.add(Run(source.substring(i + 1, end), link: true));
        i = end + 1;
        continue;
      }
    }
    text.write(c);
    i++;
  }
  flush();
  return runs;
}
