/// What PORTA does when another app takes the sound, and when it lets go.
library;

import 'dart:async';

import 'package:audio_session/audio_session.dart';
import 'package:flutter/services.dart';

/// [busy] while anything is playing, a call is on or something is recording;
/// [headphones] while the sound would not come out of a speaker.
typedef SoundState = ({bool busy, bool headphones});

const _channel = MethodChannel('porta/sound');

Future<SoundState?> readSoundState() async {
  try {
    final state = await _channel.invokeMapMethod<String, bool>('state');
    if (state == null) return null;
    return (
      busy: state['busy'] ?? true,
      headphones: state['headphones'] ?? false,
    );
  } on Exception {
    return null;
  }
}

/// Whether Android says a phone or voice call is on, or ringing. False where it
/// cannot say.
Future<bool> inCall() async {
  try {
    return await _channel.invokeMethod<bool>('call') ?? false;
  } on Exception {
    return false;
  }
}

/// A short interruption, such as a call, ends with Android saying so. Another
/// app that takes the sound for good, as short videos and status clips do, is
/// never followed by such a word, so PORTA listens for the quiet itself.
class Interruptions {
  Interruptions({
    required this.playing,
    required this.pause,
    required this.lost,
    required this.resume,
    required this.resumeLater,
    this.background = true,
    this.goOn,
    this.look = readSoundState,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  /// Music that stayed quiet longer than this is not brought back.
  static const limit = Duration(minutes: 10);

  static const _every = Duration(seconds: 1);

  /// Quiet looks in a row before going on, so the gap between two short
  /// videos does not count.
  static const _quietAfterSound = 3;

  /// The same while no other sound has been heard yet: the other app may
  /// still be loading it.
  static const _quietWithoutSound = 10;

  static final _waiting = <Interruptions>{};

  /// The person started something in PORTA: nothing else comes back by itself.
  static void somethingStarted() {
    for (final one in _waiting.toList()) {
      one.cancel();
    }
  }

  final bool Function() playing;

  /// Pauses the engine and nothing else.
  final Future<void> Function() pause;

  /// The sound is gone for good: what was held must be asked for again.
  final Future<void> Function() lost;

  /// Plays again, from inside the handling of an event.
  final Future<void> Function() resume;

  /// Plays again later; false when the sound was refused.
  final Future<bool> Function() resumeLater;

  final bool background;

  /// The person's setting, for music. Without it (videos) playback goes on
  /// after a short interruption only.
  final bool Function()? goOn;

  final Future<SoundState?> Function() look;
  final DateTime Function() _now;

  bool _afterShort = false;
  Timer? _timer;
  DateTime? _until;
  int _run = 0;
  int _quiet = 0;
  bool _heard = false;
  bool _headphones = false;

  /// Whether PORTA is listening for the other sound to end.
  bool get waiting => _until != null;

  Future<void> handle(AudioInterruptionEvent event) async {
    final forGood = event.type == AudioInterruptionType.unknown;
    if (!event.begin) {
      if (!_afterShort || forGood) return;
      _afterShort = false;
      await resume();
      return;
    }
    final ours = playing() || _afterShort;
    if (playing()) await pause();
    final wanted = background && ours && (goOn?.call() ?? true);
    if (forGood) {
      _afterShort = false;
      await lost();
      if (wanted && goOn != null) _wait();
    } else if (!waiting) {
      _afterShort = wanted;
    }
  }

  /// The person paused, stopped or left: nothing comes back by itself.
  void cancel() {
    _afterShort = false;
    _run++;
    _timer?.cancel();
    _until = null;
    _waiting.remove(this);
  }

  void _wait() {
    cancel();
    _until = _now().add(limit);
    _waiting.add(this);
    _quiet = 0;
    _heard = false;
    _headphones = false;
    unawaited(_look(_run));
  }

  Future<void> _look(int run) async {
    final state = await look();
    if (run != _run) return;
    // Headphones pulled out: going on would play aloud.
    if (state == null ||
        _now().isAfter(_until!) ||
        (_headphones && !state.headphones)) {
      cancel();
      return;
    }
    _headphones = state.headphones;
    _heard |= state.busy;
    _quiet = state.busy ? 0 : _quiet + 1;
    if (_quiet >= (_heard ? _quietAfterSound : _quietWithoutSound)) {
      final went = await resumeLater();
      if (run != _run) return;
      if (went) {
        cancel();
        return;
      }
      _quiet = 0;
    }
    _timer = Timer(_every, () => unawaited(_look(run)));
  }
}
