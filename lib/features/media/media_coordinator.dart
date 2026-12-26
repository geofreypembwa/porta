import 'dart:async';

import 'package:flutter/foundation.dart';

/// [preview] is a song heard in the preview card, which only borrows the
/// speaker.
enum MediaKind { audio, video, preview }

/// Decides which PORTA playback session may be audible.
///
/// Audio and Video each keep their own controller, queue and history. Before
/// either starts sound it calls [claim], which pauses the other one. Nothing
/// is ever resumed automatically unless the listener enabled it, because
/// unexpected playback is worse than a paused track.
///
/// Contract (see docs/ARCHITECTURE.md, "Media integration contract"):
/// - Video with sound pauses Audio and remembers that it did so.
/// - Audio pauses Video; the video keeps its saved position.
/// - When the video player closes, Audio resumes only if [resumeAudioAfterVideo]
///   is on and Audio was paused by that video.
class MediaCoordinator extends ChangeNotifier {
  final _sessions = <MediaKind, _Session>{};
  final _pausedBy = <MediaKind, MediaKind>{};
  MediaKind? _activeKind;

  /// Listener preference: resume music after a video that paused it closes.
  bool resumeAudioAfterVideo = false;

  /// The player that most recently claimed audio focus.
  MediaKind? get activeKind => _activeKind;

  void register(
    MediaKind kind, {
    required bool Function() isPlaying,
    required Future<void> Function() pause,
    required Future<void> Function() resume,
  }) {
    _sessions[kind] = _Session(isPlaying, pause, resume);
  }

  void unregister(MediaKind kind) {
    var changed = false;
    _sessions.remove(kind);
    if (_pausedBy.remove(kind) != null) changed = true;
    final pausedByKind = _pausedBy.length;
    _pausedBy.removeWhere((_, by) => by == kind);
    if (_pausedBy.length != pausedByKind) changed = true;
    if (_activeKind == kind) {
      _activeKind = null;
      changed = true;
    }
    if (changed) notifyListeners();
  }

  /// Pauses every other session that is playing, before [kind] plays.
  Future<void> claim(MediaKind kind) async {
    final changed = _activeKind != kind;
    _activeKind = kind;
    // It plays again, so it no longer waits for anyone. And what a preview had
    // paused now waits for whoever plays next, not for the preview to close.
    _pausedBy.remove(kind);
    if (kind != MediaKind.preview) {
      _pausedBy.updateAll((_, by) => by == MediaKind.preview ? kind : by);
    }
    for (final MapEntry(key: other, value: session) in _sessions.entries) {
      if (other == kind || !session.isPlaying()) continue;
      _pausedBy[other] = kind;
      await session.pause();
    }
    if (changed) notifyListeners();
  }

  /// Whether [kind] is paused because [by] started.
  bool pausedBy(MediaKind kind, MediaKind by) => _pausedBy[kind] == by;

  /// The session [kind] finished or closed. Resumes a session it paused when
  /// the listener asked for that.
  Future<void> release(MediaKind kind) async {
    var changed = false;
    if (_activeKind == kind) {
      _activeKind = null;
      changed = true;
    }
    final paused = [
      for (final MapEntry(key: other, value: by) in _pausedBy.entries)
        if (by == kind) other,
    ];
    for (final other in paused) {
      _pausedBy.remove(other);
      final resume =
          kind == MediaKind.preview ||
          (other == MediaKind.audio &&
              kind == MediaKind.video &&
              resumeAudioAfterVideo);
      if (resume) {
        _activeKind = other;
        changed = true;
        await _sessions[other]?.resume();
      }
    }
    if (changed) notifyListeners();
  }

  /// The listener resumed [kind] themselves, so it is no longer waiting.
  void resumedByUser(MediaKind kind) => _pausedBy.remove(kind);
}

class _Session {
  const _Session(this.isPlaying, this.pause, this.resume);

  final bool Function() isPlaying;
  final Future<void> Function() pause;
  final Future<void> Function() resume;
}
