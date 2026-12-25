import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../files/file_access.dart';
import '../video/presentation/video_common.dart';
import '../video/presentation/video_player_screen.dart';
import '../video/video_services.dart';
import 'media_format.dart';

/// Plays a video opened from Browse, Recent, the picker or Open with.
///
/// The file is handed to PORTA's single video controller, so the same
/// session continues in fullscreen, picture-in-picture and the floating
/// player. It plays on its own; Browse never builds a queue from a folder.
class VideoFileScreen extends StatefulWidget {
  const VideoFileScreen({
    super.key,
    required this.file,
    required this.format,
    required this.pickSubtitle,
  });

  final SelectedFile file;
  final MediaFormat format;
  final Future<SelectedFile?> Function() pickSubtitle;

  @override
  State<VideoFileScreen> createState() => _VideoFileScreenState();
}

class _VideoFileScreenState extends State<VideoFileScreen> {
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    unawaited(_play());
  }

  Future<void> _play() async {
    final playback = VideoScope.of(context).playback;
    final messenger = ScaffoldMessenger.maybeOf(context);
    await playback.playSelection(widget.file);
    final resumed = playback.resumedAt;
    if (!mounted || resumed == null) return;
    messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('Resumed at ${videoTime(resumed)}.'),
          persist: false,
          duration: const Duration(seconds: 8),
          action: SnackBarAction(
            label: 'Start over',
            onPressed: playback.startOver,
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) =>
      VideoPlayerScreen(pickSubtitle: widget.pickSubtitle);
}
