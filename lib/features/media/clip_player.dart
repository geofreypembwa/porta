/// A small player for the sounds PORTA's engine cannot play, using Android's.
library;

import 'package:flutter/services.dart';

import '../files/file_details.dart';
import 'interruptions.dart';

enum ClipKind {
  amr('AMR voice recording'),
  midi('MIDI music');

  const ClipKind(this.label);
  final String label;
}

/// The kind of [details] where only its name and type are known, as in a list.
ClipKind? clipKindOf(FileDetails details) => switch (details.extension) {
  'amr' || '3ga' => ClipKind.amr,
  'mid' || 'midi' => ClipKind.midi,
  _ => switch (details.mimeType) {
    'audio/amr' || 'audio/amr-wb' => ClipKind.amr,
    'audio/midi' || 'audio/x-midi' => ClipKind.midi,
    _ => null,
  },
};

typedef ClipState = ({Duration position, bool playing});

abstract interface class ClipPlayer {
  /// Makes the file at [path] ready and gives how long it is.
  Future<Duration> open(String path);
  Future<void> play();
  Future<void> pause();
  Future<void> seek(Duration position);
  Future<ClipState> state();
  Future<void> close();
}

class AndroidClipPlayer implements ClipPlayer {
  static const _channel = MethodChannel('porta/clip');

  @override
  Future<Duration> open(String path) async => Duration(
    milliseconds: await _channel.invokeMethod<int>('open', {'path': path}) ?? 0,
  );

  @override
  Future<void> play() {
    // Music waiting for another app's sound must not come back over this one.
    Interruptions.somethingStarted();
    return _channel.invokeMethod('play');
  }

  @override
  Future<void> pause() => _channel.invokeMethod('pause');

  @override
  Future<void> seek(Duration position) =>
      _channel.invokeMethod('seek', {'position': position.inMilliseconds});

  @override
  Future<ClipState> state() async {
    final state = await _channel.invokeMapMethod<String, Object?>('state');
    return (
      position: Duration(milliseconds: state?['position'] as int? ?? 0),
      playing: state?['playing'] == true,
    );
  }

  @override
  Future<void> close() => _channel.invokeMethod('close');
}
