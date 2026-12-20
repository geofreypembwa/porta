import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:porta/shared/highlighted_text.dart';

const _mark = TextStyle(fontWeight: FontWeight.bold);

List<String> _marked(String text, List<String> terms) => [
  for (final span in highlightSpans(text, terms, _mark))
    if (span.style == _mark) span.text!,
];

void main() {
  test('every place a word appears is marked, ignoring case', () {
    expect(_marked('Sunrise, sunrise SUNRISE', ['sunrise']), [
      'Sunrise',
      'sunrise',
      'SUNRISE',
    ]);
  });

  test('several words are marked and the text is kept whole', () {
    final spans = highlightSpans('Before Sunrise', ['sun', 'bef'], _mark);
    expect(spans.map((s) => s.text).join(), 'Before Sunrise');
    expect(_marked('Before Sunrise', ['sun', 'bef']), ['Bef', 'Sun']);
  });

  test('overlapping and touching matches become one mark', () {
    expect(_marked('abcdef', ['abc', 'cde']), ['abcde']);
    expect(_marked('abcd', ['ab', 'cd']), ['abcd']);
  });

  test('no match, no words, or empty text mark nothing', () {
    expect(_marked('Morning', ['zzz']), isEmpty);
    expect(_marked('Morning', []), isEmpty);
    expect(highlightSpans('', ['a'], _mark).single.text, '');
  });

  test('regex characters in a word are taken literally', () {
    expect(_marked('Mr. (Live) [Remix]', ['(live)', '.']), ['.', '(Live)']);
  });
}
