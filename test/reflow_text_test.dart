import 'package:flutter_test/flutter_test.dart';
import 'package:porta/features/documents/presentation/reader_text.dart';

void main() {
  group('reflowText', () {
    test('joins the lines of a paragraph and splits on blank lines', () {
      expect(
        reflowText(
          'The quick brown\nfox jumps over\nthe dog.\n\nNew idea\nhere.',
        ),
        ['The quick brown fox jumps over the dog.', 'New idea here.'],
      );
    });

    test('puts back a word split with a hyphen at a line end', () {
      expect(reflowText('a long inter-\nnational story'), [
        'a long international story',
      ]);
      // A real hyphen before a capital or a number stays.
      expect(reflowText('Anglo-\nSaxon and 1990-\n2000'), [
        'Anglo- Saxon and 1990- 2000',
      ]);
    });

    test('handles Windows line ends, blank padding and empty text', () {
      expect(reflowText('one\r\ntwo\r\n\r\n   \r\nthree'), [
        'one two',
        'three',
      ]);
      expect(reflowText(''), isEmpty);
      expect(reflowText('  \n \n\n '), isEmpty);
    });
  });
}
