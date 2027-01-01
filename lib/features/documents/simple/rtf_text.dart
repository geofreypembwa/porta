/// The words of a Rich Text file. Layout, pictures and embedded objects are
/// left out, and nothing in it is opened or run.
library;

import 'dart:typed_data';

import 'compound_file.dart';
import 'package_text.dart' show maxSimpleCharacters;

const _maxDepth = 1000;

/// Groups that hold no words of the page.
const _hidden = {
  'fonttbl', 'colortbl', 'stylesheet', 'info', 'pict', 'object', 'header', //
  'headerl', 'headerr', 'headerf', 'footer', 'footerl', 'footerr', 'footerf',
  'footnote', 'annotation', 'fldinst', 'themedata', 'colorschememapping',
  'datastore', 'latentstyles', 'listtable', 'listoverridetable', 'rsidtbl',
  'generator', 'xmlnstbl',
};

const _words = {
  'par': '\n', 'line': '\n', 'sect': '\n', 'page': '\n\n', 'row': '\n', //
  'tab': '\t', 'cell': '\t', 'emdash': '—', 'endash': '–', 'bullet': '•',
  'lquote': '‘', 'rquote': '’', 'ldblquote': '“', 'rdblquote': '”',
};

bool _letter(int c) => (c | 0x20) >= 0x61 && (c | 0x20) <= 0x7a;
bool _digit(int c) => c >= 0x30 && c <= 0x39;

String rtfText(Uint8List bytes) {
  final out = StringBuffer();
  final groups = <(bool, int)>[];
  var hidden = false;
  // How many characters follow a Unicode one for readers that lack it.
  var fallback = 1;
  var pending = 0;

  void emit(String text) {
    if (pending > 0) {
      pending--;
      return;
    }
    if (hidden) return;
    if (out.length >= maxSimpleCharacters) {
      failSimple(SimpleViewProblem.tooLarge);
    }
    out.write(text);
  }

  var i = 0;
  while (i < bytes.length) {
    final c = bytes[i++];
    if (c == 0x7b) {
      if (groups.length >= _maxDepth) failSimple();
      groups.add((hidden, fallback));
      pending = 0;
    } else if (c == 0x7d) {
      if (groups.isEmpty) break;
      (hidden, fallback) = groups.removeLast();
      pending = 0;
    } else if (c == 0x5c && i < bytes.length) {
      final next = bytes[i];
      if (_letter(next)) {
        final start = i;
        while (i < bytes.length && i - start < 32 && _letter(bytes[i])) {
          i++;
        }
        final word = String.fromCharCodes(bytes, start, i);
        int? number;
        final sign = i < bytes.length && bytes[i] == 0x2d ? -1 : 1;
        if (sign < 0) i++;
        final digits = i;
        while (i < bytes.length && i - digits < 10 && _digit(bytes[i])) {
          i++;
        }
        if (i > digits) {
          number = sign * int.parse(String.fromCharCodes(bytes, digits, i));
        }
        if (i < bytes.length && bytes[i] == 0x20) i++;
        if (_hidden.contains(word)) {
          hidden = true;
        } else if (word == 'bin') {
          // Raw bytes, which may hold braces.
          i += (number ?? 0).clamp(0, bytes.length - i);
        } else if (word == 'uc') {
          fallback = (number ?? 1).clamp(0, 16);
        } else if (word == 'u' && number != null) {
          pending = 0;
          emit(String.fromCharCode(number & 0xffff));
          pending = fallback;
        } else if (_words[word] case final text?) {
          emit(text);
        }
      } else {
        i++;
        if (next == 0x27 && i + 2 <= bytes.length) {
          final value = int.tryParse(
            String.fromCharCodes(bytes, i, i + 2),
            radix: 16,
          );
          i += 2;
          if (value != null) emit(String.fromCharCode(windows1252(value)));
        } else if (next == 0x2a) {
          // A group that a reader may pass over if it does not know it.
          hidden = true;
        } else if (next == 0x5c || next == 0x7b || next == 0x7d) {
          emit(String.fromCharCode(next));
        } else if (next == 0x7e) {
          emit('\u00a0');
        } else if (next == 0x5f) {
          emit('-');
        } else if (next == 0x0a || next == 0x0d) {
          emit('\n');
        }
      }
    } else if (c != 0x0a && c != 0x0d) {
      emit(String.fromCharCode(windows1252(c)));
    }
  }
  return out.toString().trimRight();
}
