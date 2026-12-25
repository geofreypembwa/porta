import 'dart:math';

enum QueueRepeat {
  off('Repeat off'),
  all('Repeat all'),
  one('Repeat one');

  const QueueRepeat(this.label);
  final String label;

  QueueRepeat get next => values[(index + 1) % values.length];
}

/// One position in the queue. The same item may appear more than once, so
/// entries are identified by [id] rather than by item.
///
/// Entries with [queued] true were explicitly added via `playNext` or `append`
/// so shuffle preserves explicitly queued upcoming items cleanly.
class QueueEntry<T> {
  const QueueEntry(this.id, this.track, {this.queued = false});

  final int id;

  /// The queued item: an audio track or a video.
  final T track;

  /// Whether the listener explicitly queued this entry after playback began.
  final bool queued;
}

/// An ordered playing queue shared by Audio and Video.
///
/// This class is pure logic with no engine or widget dependencies. The
/// owning controller decides when to load the entry at [index]. Item
/// equality (`==`) identifies copies of the same file, for [updateTrack].
///
/// Shuffle keeps the unshuffled order in [_original] so that turning shuffle
/// off restores it. Additions made while shuffled are recorded in both orders,
/// and explicitly queued items following the current track stay intact when
/// shuffling the remaining context tracks.
class PlayQueue<T> {
  PlayQueue({Random? random}) : _random = random ?? Random();

  final Random _random;
  List<QueueEntry<T>> _order = [];
  List<QueueEntry<T>>? _original;
  int _index = -1;
  int _nextId = 0;
  QueueRepeat repeat = QueueRepeat.off;

  /// Optional human-readable origin (playlist, album, folder, etc.) for UI display.
  String? sourceLabel;

  List<QueueEntry<T>> get entries => List.unmodifiable(_order);
  int get length => _order.length;
  bool get isEmpty => _order.isEmpty;
  bool get shuffled => _original != null;

  /// The position of the current entry, or -1 when the queue is empty.
  int get index => _index;
  QueueEntry<T>? get current =>
      _index >= 0 && _index < _order.length ? _order[_index] : null;

  List<QueueEntry<T>> get upcoming =>
      _index < 0 ? entries : List.unmodifiable(_order.skip(_index + 1));

  /// Number of contiguous explicitly queued entries directly after [current].
  int get queuedNextCount {
    if (_index < 0) return 0;
    var count = 0;
    for (var i = _index + 1; i < _order.length; i++) {
      if (!_order[i].queued) break;
      count++;
    }
    return count;
  }

  List<QueueEntry<T>> _wrap(Iterable<T> tracks, {bool queued = false}) => [
    for (final track in tracks) QueueEntry<T>(_nextId++, track, queued: queued),
  ];

  /// Replaces the queue with [tracks] and makes [start] current.
  ///
  /// With [shuffle], the chosen track plays first and the rest follow in a
  /// random order. Without a chosen track a random one starts.
  void replace(
    List<T> tracks, {
    int? start,
    bool shuffle = false,
    String? sourceLabel,
  }) {
    final entries = _wrap(tracks);
    _original = null;
    _order = entries;
    this.sourceLabel = sourceLabel;
    if (entries.isEmpty) {
      _index = -1;
      return;
    }
    _index = (start ?? 0).clamp(0, entries.length - 1);
    if (shuffle) {
      if (start == null) _index = _random.nextInt(entries.length);
      _shuffle();
    }
  }

  /// The order before shuffle, by entry, or null when not shuffled.
  List<int>? get originalIds => _original?.map((entry) => entry.id).toList();

  /// Puts back a saved queue: [tracks] in the order they play, with
  /// [original] naming their places before shuffle.
  void restore(
    List<T> tracks, {
    required int index,
    List<int>? original,
    QueueRepeat repeat = QueueRepeat.off,
    String? sourceLabel,
  }) {
    replace(tracks, start: index, sourceLabel: sourceLabel);
    this.repeat = repeat;
    if (original == null) return;
    final places = {
      ...original.where((place) => place >= 0 && place < _order.length),
      for (var i = 0; i < _order.length; i++) i,
    };
    _original = [for (final place in places) _order[place]];
  }

  /// Inserts [tracks] immediately after the current entry.
  void playNext(List<T> tracks) {
    if (tracks.isEmpty) return;
    if (_order.isEmpty) {
      replace(tracks);
      return;
    }
    final entries = _wrap(tracks, queued: true);
    final current = this.current;
    _order.insertAll(_index + 1, entries);
    final original = _original;
    if (original != null && current != null) {
      final position = original.indexWhere((entry) => entry.id == current.id);
      original.insertAll(position + 1, entries);
    }
  }

  /// Adds [tracks] to the end of the queue.
  void append(List<T> tracks) {
    if (tracks.isEmpty) return;
    if (_order.isEmpty) {
      replace(tracks);
      return;
    }
    final entries = _wrap(tracks, queued: true);
    _order.addAll(entries);
    _original?.addAll(entries);
  }

  /// Inserts [track] so that it occupies [position] in the visible order.
  void insertAt(int position, T track) {
    if (_order.isEmpty) {
      replace([track]);
      return;
    }
    final at = position.clamp(0, _order.length);
    final entry = _wrap([track]).single;
    _order.insert(at, entry);
    _original?.add(entry);
    if (at <= _index) _index++;
  }

  /// Moves the entry at [from] so that it ends at [to] in the visible order.
  void move(int from, int to) {
    if (from < 0 || from >= _order.length) return;
    final target = to.clamp(0, _order.length - 1);
    if (from == target) return;
    final current = this.current;
    final entry = _order.removeAt(from);
    _order.insert(target, entry);
    if (current != null) {
      _index = _order.indexWhere((item) => item.id == current.id);
    }
  }

  /// Removes the entry at [position]. Returns true when it was the current
  /// entry. The entry that followed it becomes current, if any.
  bool removeAt(int position) {
    if (position < 0 || position >= _order.length) return false;
    final removed = _order.removeAt(position);
    _original?.removeWhere((entry) => entry.id == removed.id);
    final wasCurrent = position == _index;
    if (_order.isEmpty) {
      clear();
    } else if (position < _index) {
      _index--;
    } else if (wasCurrent && _index >= _order.length) {
      // The final entry was current. Repeat all wraps to the start.
      // Otherwise the new final entry becomes current and the caller stops.
      _index = repeat == QueueRepeat.all ? 0 : _order.length - 1;
    }
    return wasCurrent;
  }

  /// Removes only contiguous explicitly queued entries directly after [current].
  void clearNextQueued() {
    final count = queuedNextCount;
    if (count == 0) return;
    final removed = _order
        .sublist(_index + 1, _index + 1 + count)
        .map((e) => e.id)
        .toSet();
    _order.removeRange(_index + 1, _index + 1 + count);
    _original?.removeWhere((entry) => removed.contains(entry.id));
  }

  /// Removes every entry after the current one.
  void clearUpcoming() {
    if (_index < 0) return;
    final removed = _order.sublist(_index + 1).map((e) => e.id).toSet();
    _order.removeRange(_index + 1, _order.length);
    _original?.removeWhere((entry) => removed.contains(entry.id));
  }

  void clear() {
    _order = [];
    _original = null;
    _index = -1;
    sourceLabel = null;
  }

  /// Makes [position] current. Returns false for an invalid position.
  bool jump(int position) {
    if (position < 0 || position >= _order.length) return false;
    _index = position;
    return true;
  }

  void setShuffle(bool enabled) {
    if (enabled == shuffled || _order.isEmpty) return;
    if (enabled) {
      _shuffle();
      return;
    }
    final current = this.current;
    _order = _original!;
    _original = null;
    _index = current == null
        ? 0
        : _order.indexWhere((entry) => entry.id == current.id);
  }

  /// Puts the current entry first, keeps leading/trailing explicitly queued
  /// entries in place, and randomizes the remaining context tracks.
  void _shuffle() {
    _original = [..._order];
    final current = _order[_index];
    final split = _index + 1 + queuedNextCount;
    final leadingQueued = _order.sublist(_index + 1, split);
    final trailingQueued = <QueueEntry<T>>[];
    final pool = <QueueEntry<T>>[];
    for (var i = 0; i < _order.length; i++) {
      if (i == _index || (i > _index && i < split)) continue;
      final entry = _order[i];
      if (i >= split && entry.queued) {
        trailingQueued.add(entry);
      } else {
        pool.add(entry);
      }
    }
    pool.shuffle(_random);
    _order = [current, ...leadingQueued, ...pool, ...trailingQueued];
    _index = 0;
  }

  /// The entry to load when the current one finishes by itself.
  int? get automaticNext {
    if (_index < 0) return null;
    if (repeat == QueueRepeat.one) return _index;
    if (_index + 1 < _order.length) return _index + 1;
    return repeat == QueueRepeat.all ? 0 : null;
  }

  /// The entry to load when the listener presses Next. Repeat one does not
  /// trap the listener on the same track.
  int? get manualNext {
    if (_index < 0) return null;
    if (_index + 1 < _order.length) return _index + 1;
    return repeat == QueueRepeat.off ? null : 0;
  }

  int? get manualPrevious {
    if (_index < 0) return null;
    if (_index > 0) return _index - 1;
    return repeat == QueueRepeat.off ? null : _order.length - 1;
  }

  /// Swaps every entry for which [matches] is true with [replacement], keeping
  /// its place and its "queued next" mark. Used when a file was renamed.
  void replaceWhere(bool Function(T track) matches, T replacement) {
    QueueEntry<T> swap(QueueEntry<T> entry) => matches(entry.track)
        ? QueueEntry<T>(entry.id, replacement, queued: entry.queued)
        : entry;
    _order = _order.map(swap).toList();
    _original = _original?.map(swap).toList();
  }

  /// Replaces every queued copy of a track, for example after tags load.
  void updateTrack(T track) {
    QueueEntry<T> swap(QueueEntry<T> entry) => entry.track == track
        ? QueueEntry<T>(entry.id, track, queued: entry.queued)
        : entry;
    _order = _order.map(swap).toList();
    _original = _original?.map(swap).toList();
  }
}
