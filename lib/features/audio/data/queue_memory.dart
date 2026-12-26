import 'dart:async';
import 'dart:io';

import '../../files/file_details.dart';
import '../domain/audio_track.dart';
import '../playback/audio_controller.dart';
import '../../media/play_queue.dart';
import 'json_file.dart';

/// Keeps the music queue, the song and the second across restarts.
///
/// Only library files are written: never a Haven file or one handed over for
/// a single viewing. Restoring leaves the queue paused, with no player.
class QueueMemory {
  QueueMemory(
    this.controller,
    this._file, {
    bool Function(Uri reference)? isAway,
    Future<bool> Function(Uri reference)? exists,
    this._now = DateTime.now,
  }) : _isAway = isAway ?? ((_) => false),
       _exists = exists ?? _onDisk;

  static const maxTracks = 1000;
  static const interval = Duration(seconds: 15);

  final AudioController controller;
  final JsonFile _file;
  final bool Function(Uri) _isAway;
  final Future<bool> Function(Uri) _exists;
  final DateTime Function() _now;

  int? _written;
  DateTime _writtenAt = DateTime.fromMillisecondsSinceEpoch(0);
  bool _listening = false;

  /// Set while the file holds more than the queue does, so it is left as it is
  /// until something plays.
  bool _keep = false;

  static Future<bool> _onDisk(Uri reference) async =>
      reference.scheme != 'file' || await File.fromUri(reference).exists();

  static bool _storable(Uri reference) =>
      reference.scheme == 'file' || reference.scheme == 'content';

  /// Puts the saved queue back, then follows every change.
  Future<void> restore() async {
    try {
      if (controller.store.rememberQueue && !controller.active) {
        await _restore(await _file.read());
      }
    } on Exception {
      // A damaged or unreadable file costs only the remembered queue.
    }
    _listening = true;
    controller.addListener(_changed);
    controller.store.addListener(_changed);
  }

  Future<void> _restore(Map<String, dynamic> data) async {
    final saved = data['tracks'];
    if (saved is! List) return;
    final current = data['index'];
    final tracks = <AudioTrack>[];
    // Where each saved place ended up, for the order before shuffle.
    final places = <int, int>{};
    var index = 0;
    var found = false;
    for (var i = 0; i < saved.length && i < maxTracks; i++) {
      final read = _decode(saved[i]);
      final track = read == null ? null : _known(read);
      if (track == null || _isAway(track.reference)) {
        continue;
      }
      if (!await _exists(track.reference)) {
        // Perhaps only for now, on a card not yet read: do not forget it.
        _keep = true;
        continue;
      }
      // The saved song, or the first one after it that is still there.
      if (current is int && i >= current && !found) {
        found = true;
        index = tracks.length;
      }
      places[i] = tracks.length;
      tracks.add(track);
    }
    if (tracks.isEmpty) return;
    final sameSong = current is int && places[current] == index;
    controller.restore(
      tracks,
      index: index,
      position: Duration(
        milliseconds: sameSong && data['ms'] is int ? data['ms'] as int : 0,
      ),
      original: switch (data['original']) {
        final List<dynamic> order => [
          for (final place in order)
            if (places[place] case final int now) now,
        ],
        _ => null,
      },
      repeat: QueueRepeat.values.asNameMap()[data['repeat']] ?? QueueRepeat.off,
      sourceLabel: data['source'] is String ? data['source'] as String : null,
    );
  }

  /// The queue may have been saved before a song's tags were read, so what has
  /// been learnt about it since, edits included, comes first.
  AudioTrack _known(AudioTrack track) {
    final cached = controller.store.entry(track.reference);
    final tags = cached?.tags ?? track.tags;
    final edited = controller.store.trackOverride(track.reference);
    return track.withTags(
      edited == null ? tags : tags.overriddenBy(edited),
      duration: cached?.duration,
    );
  }

  static AudioTrack? _decode(Object? value) {
    if (value is! Map<String, dynamic>) return null;
    final reference = Uri.tryParse(value['uri'] is String ? value['uri'] : '');
    final name = value['name'];
    if (reference == null || !_storable(reference) || name is! String) {
      return null;
    }
    return AudioTrack(
      reference: reference,
      details: FileDetails(
        name: name,
        byteLength: value['bytes'] is int ? value['bytes'] as int : null,
      ),
      tags: AudioTags.decode(value['tags']) ?? AudioTags.empty,
      duration: value['length'] is int
          ? Duration(milliseconds: value['length'] as int)
          : null,
    );
  }

  static Map<String, Object?> _encode(AudioTrack track) => {
    'uri': track.reference.toString(),
    'name': track.details.name,
    'bytes': ?track.details.byteLength,
    'length': ?track.duration?.inMilliseconds,
    'tags': {
      'title': ?track.tags.title,
      'artist': ?track.tags.artist,
      'album': ?track.tags.album,
      if (track.tags.hasArtwork) 'art': true,
    },
  };

  /// What makes the file worth writing again at once.
  int get _shape {
    final queue = controller.queue;
    return Object.hash(
      controller.store.rememberQueue,
      queue.index,
      queue.shuffled,
      queue.repeat,
      controller.playing,
      Object.hashAll([
        for (final entry in queue.entries) entry.track.reference,
      ]),
    );
  }

  void _changed() {
    final shape = _shape;
    final due = controller.playing && _now().difference(_writtenAt) >= interval;
    if (shape != _written || due) unawaited(save());
  }

  /// Runs [stop], which empties the queue, and keeps what was remembered: for
  /// when Android ends PORTA rather than the listener ending the music.
  Future<void> keepThrough(Future<void> Function() stop) async {
    await save();
    _keep = true;
    await stop();
  }

  /// Writes the queue as it is now, or forgets it.
  Future<void> save() async {
    if (!_listening) return;
    if (_keep) {
      if (!controller.playing && controller.store.rememberQueue) return;
      _keep = false;
    }
    // A file from outside, slotted into the queue and playing, is not written
    // and must not cost the queue around it.
    final current = controller.queue.current;
    if (controller.store.rememberQueue &&
        current != null &&
        !_storable(current.track.reference) &&
        controller.queue.entries.any((e) => _storable(e.track.reference))) {
      return;
    }
    _written = _shape;
    _writtenAt = _now();
    try {
      await _file.write(_snapshot());
    } on Exception {
      _written = null;
    }
  }

  Map<String, Object?> _snapshot() {
    final queue = controller.queue;
    final current = queue.current;
    if (!controller.store.rememberQueue ||
        current == null ||
        !_storable(current.track.reference)) {
      return {};
    }
    // A very long queue keeps the part around the current song.
    final all = [
      for (final entry in queue.entries)
        if (_storable(entry.track.reference)) entry,
    ];
    final at = all.indexWhere((entry) => entry.id == current.id);
    final from = at < maxTracks ~/ 2 ? 0 : at - maxTracks ~/ 2;
    final kept = all.skip(from).take(maxTracks).toList();
    final places = {for (var i = 0; i < kept.length; i++) kept[i].id: i};
    return {
      'tracks': [for (final entry in kept) _encode(entry.track)],
      'index': at - from,
      'ms': controller.state.position.inMilliseconds,
      'original': ?queue.originalIds?.map((id) => places[id]).nonNulls.toList(),
      'repeat': queue.repeat.name,
      'source': ?queue.sourceLabel,
    };
  }

  void dispose() {
    _listening = false;
    controller.removeListener(_changed);
    controller.store.removeListener(_changed);
  }
}
