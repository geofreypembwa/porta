import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../audio/audio_services.dart';
import '../audio/presentation/now_playing_screen.dart';
import '../files/file_access.dart';
import 'media_format.dart';

/// Plays an audio file opened from Browse, Recent, the picker or Open with.
///
/// The file is handed to PORTA's single audio controller, so leaving this
/// screen does not stop playback and the mini-player keeps showing it.
class AudioPlayerScreen extends StatefulWidget {
  const AudioPlayerScreen({
    super.key,
    required this.file,
    required this.format,
  });

  final SelectedFile file;
  final MediaFormat format;

  @override
  State<AudioPlayerScreen> createState() => _AudioPlayerScreenState();
}

class _AudioPlayerScreenState extends State<AudioPlayerScreen> {
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    unawaited(AudioScope.of(context).controller.playSelection(widget.file));
  }

  @override
  Widget build(BuildContext context) => const NowPlayingScreen();
}
