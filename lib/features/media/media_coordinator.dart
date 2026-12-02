import 'dart:async';

enum MediaKind { audio, video }

/// Decides which PORTA playback session may be audible.
///
/// Audio and Video each keep their own controller, queue and history. Before
/// either starts sound it calls [claim], which pauses the other one. Nothing
/// is ever resumed automatically unless the listener enabled it, because
/// unexpected playback is worse than a paused track.
///
/// Contract (see docs/design/MEDIA-INTEGRATION-CONTRACT.md):
/// - Video with sound pauses Audio and remembers that it did so.
/// - Audio pauses Video; the video keeps its saved position.
/// - When the video player closes, Audio resumes only if [resumeAudioAfterVideo]
///   is on and Audio was paused by that video.
class MediaCoordinator {
  final _sessions = <MediaKind, _Session>{};
  final _pausedBy = <MediaKind, MediaKind>{};

  /// Listener preference: resume music after a video that paused it closes.
  bool resumeAudioAfterVideo = false;

  void register(
    MediaKind kind, {
    required bool Function() isPlaying,
    required Future<void> Function() pause,
    required Future<void> Function() resume,
  }) {
    _sessions[kind] = _Session(isPlaying, pause, resume);
  }

  void unregister(MediaKind kind) {
    _sessions.remove(kind);
    _pausedBy.remove(kind);
  }

  /// Pauses every other session that is playing, before [kind] plays.
  Future<void> claim(MediaKind kind) async {
    for (final MapEntry(key: other, value: session) in _sessions.entries) {
      if (other == kind || !session.isPlaying()) continue;
      _pausedBy[other] = kind;
      await session.pause();
    }
  }

  /// Whether [kind] is paused because [by] started.
  bool pausedBy(MediaKind kind, MediaKind by) => _pausedBy[kind] == by;

  /// The session [kind] finished or closed. Resumes a session it paused when
  /// the listener asked for that.
  Future<void> release(MediaKind kind) async {
    final paused = [
      for (final MapEntry(key: other, value: by) in _pausedBy.entries)
        if (by == kind) other,
    ];
    for (final other in paused) {
      _pausedBy.remove(other);
      final resume =
          other == MediaKind.audio &&
          kind == MediaKind.video &&
          resumeAudioAfterVideo;
      if (resume) await _sessions[other]?.resume();
    }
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
