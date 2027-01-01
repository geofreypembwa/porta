/// An eBook read into parts of blocks for PORTA to draw. Pictures, fonts and
/// page layout are left out; nothing is fetched or run.
library;

import '../formats/markdown.dart';
import '../simple/compound_file.dart';

/// The most text one book may hold.
const maxBookCharacters = 8 * 1024 * 1024;

/// A longer chapter is cut into parts, so that none takes long to lay out.
const _partCharacters = 30000;

const _maxParts = 5000;

class BookPart {
  const BookPart(this.title, this.blocks, {this.continued = false});

  final String title;
  final List<Block> blocks;

  /// Whether it carries on the chapter before it.
  final bool continued;
}

class Book {
  const Book(this.parts, {this.title, this.author});

  final List<BookPart> parts;
  final String? title;
  final String? author;
}

int blockLength(Block block) =>
    block.text.length + block.runs.fold(0, (sum, run) => sum + run.text.length);

/// Gathers chapters, cutting long ones and holding the book to its limits.
class BookBuilder {
  final parts = <BookPart>[];
  var _characters = 0;

  void add(String? title, List<Block> blocks) {
    if (blocks.isEmpty) return;
    final heading = blocks
        .where((block) => block.kind == BlockKind.heading)
        .firstOrNull;
    var name = (title ?? heading?.runs.map((run) => run.text).join() ?? '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (name.isEmpty) name = 'Part ${parts.length + 1}';
    if (name.length > 120) name = '${name.substring(0, 119)}…';

    var start = 0;
    var length = 0;
    var continued = false;
    for (var i = 0; i < blocks.length; i++) {
      final size = blockLength(blocks[i]);
      _characters += size;
      if (_characters > maxBookCharacters) {
        failSimple(SimpleViewProblem.tooLarge);
      }
      if (length > 0 && length + size > _partCharacters) {
        _part(name, blocks.sublist(start, i), continued);
        start = i;
        length = 0;
        continued = true;
      }
      length += size;
    }
    _part(name, blocks.sublist(start), continued);
  }

  void _part(String name, List<Block> blocks, bool continued) {
    if (parts.length >= _maxParts) failSimple(SimpleViewProblem.tooLarge);
    parts.add(BookPart(name, blocks, continued: continued));
  }

  Book build({String? title, String? author}) {
    if (parts.isEmpty) failSimple();
    return Book(parts, title: title, author: author);
  }
}
