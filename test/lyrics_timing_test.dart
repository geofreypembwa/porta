import 'package:flutter_test/flutter_test.dart';
import 'package:porta/features/audio/domain/lyrics.dart';

void main() {
  group('LyricsTiming', () {
    test('no timing changes nothing', () {
      const t = LyricsTiming.none;
      expect(t.isNone, isTrue);
      expect(
        t.toLyric(const Duration(seconds: 42)),
        const Duration(seconds: 42),
      );
      expect(
        t.toAudio(const Duration(seconds: 42)),
        const Duration(seconds: 42),
      );
    });

    test('an offset alone is a plain shift in both directions', () {
      const t = LyricsTiming(Duration(seconds: 2));
      expect(
        t.toLyric(const Duration(seconds: 10)),
        const Duration(seconds: 8),
      );
      expect(
        t.toAudio(const Duration(seconds: 8)),
        const Duration(seconds: 10),
      );
    });

    test('two points give the shift and the stretch that fit both', () {
      // A line timed 10 s heard at 12 s, and one timed 190 s heard at 193.6 s:
      // the audio runs 2% slower than the file.
      final t = LyricsTiming.fromPoints(
        lyricA: const Duration(seconds: 10),
        audioA: const Duration(seconds: 12),
        lyricB: const Duration(seconds: 190),
        audioB: const Duration(milliseconds: 193600),
      )!;
      expect(t.rate, closeTo(181.6 / 180, 1e-9));
      expect(
        t.toAudio(const Duration(seconds: 10)).inMilliseconds,
        closeTo(12000, 1),
      );
      expect(
        t.toAudio(const Duration(seconds: 190)).inMilliseconds,
        closeTo(193600, 1),
      );
      // And back again: what is heard at 193.6 s is the line timed 190 s.
      expect(
        t.toLyric(const Duration(milliseconds: 193600)).inMilliseconds,
        closeTo(190000, 1),
      );
    });

    test('points that agree on the rate give a pure shift', () {
      final t = LyricsTiming.fromPoints(
        lyricA: const Duration(seconds: 5),
        audioA: const Duration(seconds: 8),
        lyricB: const Duration(seconds: 105),
        audioB: const Duration(seconds: 108),
      )!;
      expect(t.rate, closeTo(1, 1e-9));
      expect(t.offset.inMilliseconds, closeTo(3000, 1));
    });

    test('points too close, reversed or implausible are refused', () {
      Duration s(int v) => Duration(seconds: v);
      expect(
        LyricsTiming.fromPoints(
          lyricA: s(10),
          audioA: s(10),
          lyricB: s(20),
          audioB: s(20),
        ),
        isNull,
        reason: 'under 20 s apart',
      );
      expect(
        LyricsTiming.fromPoints(
          lyricA: s(100),
          audioA: s(100),
          lyricB: s(40),
          audioB: s(40),
        ),
        isNull,
        reason: 'wrong order',
      );
      expect(
        LyricsTiming.fromPoints(
          lyricA: s(10),
          audioA: s(10),
          lyricB: s(110),
          audioB: s(300),
        ),
        isNull,
        reason: 'a 90% stretch is not one recording',
      );
    });
  });
}
