import 'package:flutter_test/flutter_test.dart';
import 'package:porta/features/audio/domain/lyrics_search.dart';

void main() {
  const lines = ['Hello, darkness!', '', 'My old friend', 'I’ve come to talk'];

  test('finds a line whatever its capitals and punctuation', () {
    expect(matchingLyric(lines, 'hello darkness'), 'Hello, darkness!');
    expect(matchingLyric(lines, "IVE  come"), 'I’ve come to talk');
    expect(matchingLyric(lines, 'nothing here'), isNull);
  });

  test('a phrase can run into the next line', () {
    expect(
      matchingLyric(lines, 'darkness my old'),
      'Hello, darkness! / My old friend',
    );
    expect(
      matchingLyric(lines, 'old friend i’ve'),
      'My old friend / I’ve come to talk',
    );
  });

  test('a match starts at a word, and may end inside one', () {
    expect(matchingLyric(lines, 'ello'), isNull);
    expect(matchingLyric(lines, 'dark'), 'Hello, darkness!');
  });

  test('one or two letters are not searched for', () {
    expect(matchingLyric(lines, 'my'), isNull);
    expect(canSearchLyrics(' a! '), isFalse);
    expect(canSearchLyrics('old'), isTrue);
  });

  test('other scripts are searched', () {
    expect(matchingLyric(['Сердце моё поёт'], 'сердце моё'), isNotNull);
    expect(matchingLyric(['दिल से दिल तक'], 'दिल से'), isNotNull);
  });
}
