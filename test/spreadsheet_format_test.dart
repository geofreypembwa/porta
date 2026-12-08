import 'package:flutter_test/flutter_test.dart';
import 'package:porta/features/documents/spreadsheet/number_format.dart';

void main() {
  test('a crafted fraction format is bounded', () {
    final code = '0/${'?' * 200}';
    final watch = Stopwatch()..start();
    final text = formatNumber(0.5, code);
    watch.stop();

    expect(text, isNotEmpty);
    expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
  });

  test('common fraction formats still render', () {
    expect(formatNumber(0.5, '# ?/?'), '1/2');
    expect(formatNumber(1.25, '# ??/??'), '1 1/4');
    expect(formatNumber(0.25, '# ?/8'), '2/8');
  });
}
