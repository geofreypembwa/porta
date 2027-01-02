/// Where a song's lyrics can come from, in the order PORTA prefers them:
/// added in PORTA, the `.lrc` file beside it, and the words inside the file.
enum LyricsSource { added, file, song }

class LyricLine {
  const LyricLine(this.text, [this.time]);

  final String text;

  /// The time this line starts, for synchronized lyrics.
  final Duration? time;
}

/// Plain or synchronized lyrics parsed from embedded text or an LRC file.
class Lyrics {
  const Lyrics(this.lines, {required this.synced});

  final List<LyricLine> lines;
  final bool synced;

  bool get isEmpty => lines.every((line) => line.text.trim().isEmpty);

  /// The index of the line that is current at [position], or -1 before the
  /// first timed line. Always -1 for plain lyrics.
  int lineAt(Duration position) {
    if (!synced) return -1;
    var low = 0;
    var high = lines.length - 1;
    var found = -1;
    while (low <= high) {
      final middle = (low + high) >> 1;
      if (lines[middle].time! <= position) {
        found = middle;
        low = middle + 1;
      } else {
        high = middle - 1;
      }
    }
    return found;
  }
}

/// [lyrics] as the text of an `.lrc` file, with [timing] written into the
/// times, so that other players show the lines when PORTA does.
String formatLrc(Lyrics lyrics, [LyricsTiming timing = LyricsTiming.none]) {
  String two(int value) => '$value'.padLeft(2, '0');
  final text = StringBuffer();
  for (final line in lyrics.lines) {
    if (line.time case final time? when lyrics.synced) {
      final at = _clamp(timing.toAudio(time));
      final hundredths = (at.inMilliseconds / 10).round();
      text.write(
        '[${two(hundredths ~/ 6000)}:${two(hundredths ~/ 100 % 60)}.'
        '${two(hundredths % 100)}]',
      );
    }
    text.writeln(line.text);
  }
  return text.toString();
}

final _timeTag = RegExp(r'\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]');
final _offsetTag = RegExp(
  r'^\[offset:\s*([+-]?\d+)\s*\]',
  caseSensitive: false,
);
final _infoTag = RegExp(r'^\[[a-zA-Z]+:.*\]$');

/// Parses LRC text. Text without time tags is returned as plain lyrics.
///
/// [adjust] shifts every timestamp, in addition to any `[offset:]` tag in the
/// file. A positive value shows lines earlier, as the LRC format defines.
Lyrics parseLyrics(String source, {Duration adjust = Duration.zero}) {
  final timed = <LyricLine>[];
  final plain = <LyricLine>[];
  var offset = adjust;
  for (final raw in source.replaceAll('\r\n', '\n').split(RegExp(r'[\r\n]'))) {
    final line = raw.trim();
    if (_offsetTag.firstMatch(line) case final match?) {
      offset += Duration(milliseconds: int.parse(match.group(1)!));
      continue;
    }
    // Only consecutive time tags at the start of a line are timestamps.
    final tags = <Match>[];
    var end = 0;
    for (
      var match = _timeTag.matchAsPrefix(line);
      match != null;
      match = _timeTag.matchAsPrefix(line, end)
    ) {
      tags.add(match);
      end = match.end;
    }
    if (tags.isEmpty) {
      if (_infoTag.hasMatch(line)) continue;
      plain.add(LyricLine(line));
      continue;
    }
    final text = line.substring(end).trim();
    for (final tag in tags) {
      final minutes = int.parse(tag.group(1)!);
      final seconds = int.parse(tag.group(2)!);
      final fraction = tag.group(3);
      final millis = fraction == null
          ? 0
          : int.parse(fraction.padRight(3, '0').substring(0, 3));
      timed.add(
        LyricLine(
          text,
          Duration(minutes: minutes, seconds: seconds, milliseconds: millis),
        ),
      );
    }
  }
  if (timed.isEmpty) {
    while (plain.isNotEmpty && plain.first.text.trim().isEmpty) {
      plain.removeAt(0);
    }
    while (plain.isNotEmpty && plain.last.text.trim().isEmpty) {
      plain.removeLast();
    }
    return Lyrics(plain, synced: false);
  }
  timed.sort((a, b) => a.time!.compareTo(b.time!));
  return Lyrics([
    for (final line in timed) LyricLine(line.text, _clamp(line.time! - offset)),
  ], synced: true);
}

Duration _clamp(Duration value) =>
    value < Duration.zero ? Duration.zero : value;

/// How a song's lyric times line up with its audio: the audio reaches a line
/// at `rate * lyricTime + offset`. An [offset] alone moves every line by the
/// same amount; the [rate] stretches the lyrics, for a recording slightly
/// faster or slower than the one the file was timed against (the file then
/// drifts further out of step the longer the song plays).
class LyricsTiming {
  const LyricsTiming(this.offset, [this.rate = 1]);

  static const none = LyricsTiming(Duration.zero);

  /// The widest stretch accepted, 10% either way.
  static const minRate = 0.9;
  static const maxRate = 1.1;

  /// Two points closer together than this say too little about the drift.
  static const minSpan = Duration(seconds: 20);

  final Duration offset;
  final double rate;

  bool get isNone => offset == Duration.zero && rate == 1;

  /// The lyric time being sung when the audio is at [position].
  Duration toLyric(Duration position) => Duration(
    microseconds: ((position - offset).inMicroseconds / rate).round(),
  );

  /// Where in the audio the lyric at [lyric] is sung.
  Duration toAudio(Duration lyric) =>
      Duration(microseconds: (lyric.inMicroseconds * rate).round()) + offset;

  LyricsTiming withOffset(Duration value) => LyricsTiming(value, rate);

  /// The timing that puts [lyricA] at [audioA] and [lyricB] at [audioB], where
  /// the listener heard those lines sung. Null when the two points are too
  /// close together, in the wrong order, or imply a stretch beyond what a
  /// real recording would have.
  static LyricsTiming? fromPoints({
    required Duration lyricA,
    required Duration audioA,
    required Duration lyricB,
    required Duration audioB,
  }) {
    final lyricSpan = lyricB - lyricA;
    final audioSpan = audioB - audioA;
    if (lyricSpan < minSpan || audioSpan < minSpan) return null;
    final rate = audioSpan.inMicroseconds / lyricSpan.inMicroseconds;
    if (rate < minRate || rate > maxRate) return null;
    final offsetMicros = audioA.inMicroseconds - rate * lyricA.inMicroseconds;
    const limit = 600000000;
    if (offsetMicros.abs() > limit) return null;
    return LyricsTiming(Duration(microseconds: offsetMicros.round()), rate);
  }
}
