/// What was listened to in one month, kept on the device for the Recap.
///
/// Stored data is untrusted: [decode] limits every number and string.
class RecapMonth {
  RecapMonth();

  /// Most tracks kept per month; the least played are dropped beyond this.
  static const maxTracks = 400;

  int milliseconds = 0;
  int plays = 0;
  final tracks = <String, RecapTrack>{};

  void add(String key, String title, String artist, int ms, bool play) {
    milliseconds += ms;
    if (play) plays++;
    final track = tracks.putIfAbsent(key, () => RecapTrack(title, artist));
    track.milliseconds += ms;
    if (play) track.plays++;
    if (tracks.length > maxTracks) {
      final least = tracks.entries.reduce(
        (a, b) => a.value.milliseconds <= b.value.milliseconds ? a : b,
      );
      tracks.remove(least.key);
    }
  }

  Map<String, Object> toJson() => {
    'ms': milliseconds,
    'plays': plays,
    'tracks': {
      for (final MapEntry(:key, :value) in tracks.entries) key: value.toJson(),
    },
  };

  static RecapMonth? decode(Object? value) {
    if (value is! Map) return null;
    final month = RecapMonth();
    month.milliseconds = _count(value['ms']);
    month.plays = _count(value['plays']);
    if (value['tracks'] case final Map tracks) {
      for (final MapEntry(:key, :value) in tracks.entries.take(maxTracks)) {
        final track = RecapTrack.decode(value);
        if (key is String && track != null) month.tracks[key] = track;
      }
    }
    return month;
  }
}

int _count(Object? value) =>
    value is num && value.isFinite ? value.toInt().clamp(0, 1 << 40) : 0;

String _text(Object? value, String fallback) =>
    value is String && value.isNotEmpty
    ? (value.length > 200 ? value.substring(0, 200) : value)
    : fallback;

class RecapTrack {
  RecapTrack(this.title, this.artist);

  final String title;
  final String artist;
  int milliseconds = 0;
  int plays = 0;

  Map<String, Object> toJson() => {
    't': title,
    'a': artist,
    'ms': milliseconds,
    'p': plays,
  };

  static RecapTrack? decode(Object? value) {
    if (value is! Map) return null;
    return RecapTrack(_text(value['t'], 'Unknown'), _text(value['a'], ''))
      ..milliseconds = _count(value['ms'])
      ..plays = _count(value['p']);
  }
}

/// A year of listening, worked out from its months.
class RecapYear {
  RecapYear(this.year, Map<String, RecapMonth> months) {
    for (var m = 1; m <= 12; m++) {
      final key = '$year-${m.toString().padLeft(2, '0')}';
      final month = months[key];
      monthMilliseconds[m - 1] = month?.milliseconds ?? 0;
      if (month == null) continue;
      milliseconds += month.milliseconds;
      plays += month.plays;
      for (final MapEntry(:key, :value) in month.tracks.entries) {
        final total = tracks.putIfAbsent(
          key,
          () => RecapTrack(value.title, value.artist),
        );
        total.milliseconds += value.milliseconds;
        total.plays += value.plays;
        final name = value.artist.isEmpty ? 'Unknown artist' : value.artist;
        artists[name] = (artists[name] ?? 0) + value.milliseconds;
      }
    }
  }

  final int year;
  int milliseconds = 0;
  int plays = 0;
  final monthMilliseconds = List<int>.filled(12, 0);
  final tracks = <String, RecapTrack>{};
  final artists = <String, int>{};

  bool get isEmpty => milliseconds == 0 && plays == 0;

  /// The most listened tracks, by time and then plays.
  List<RecapTrack> topTracks([int count = 5]) {
    final list = tracks.values.toList()
      ..sort((a, b) {
        final byTime = b.milliseconds.compareTo(a.milliseconds);
        return byTime != 0 ? byTime : b.plays.compareTo(a.plays);
      });
    return list.take(count).toList();
  }

  /// The most listened artists as (name, milliseconds).
  List<(String, int)> topArtists([int count = 5]) {
    final list = artists.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return [for (final e in list.take(count)) (e.key, e.value)];
  }

  /// The busiest month, 1 to 12, or null when nothing was played.
  int? get busiestMonth {
    var best = -1;
    var most = 0;
    for (var i = 0; i < 12; i++) {
      if (monthMilliseconds[i] > most) {
        most = monthMilliseconds[i];
        best = i;
      }
    }
    return best < 0 ? null : best + 1;
  }
}
