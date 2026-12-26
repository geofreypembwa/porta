import 'dart:async';
import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:material_ui/material_ui.dart';

import '../../../shared/messages.dart';
import '../../files/file_details.dart';
import '../../library/local_library.dart';
import '../video_services.dart';
import 'video_list_view.dart';

/// Lets video files be dropped onto the window on a computer, to play them.
/// Nothing is moved, copied or added to a folder. This is the only place the
/// drag and drop package is used.
class VideoDropArea extends StatefulWidget {
  const VideoDropArea({super.key, required this.child});

  /// Most videos one drop can queue.
  static const maxDropped = 200;

  final Widget child;

  @override
  State<VideoDropArea> createState() => _VideoDropAreaState();
}

class _VideoDropAreaState extends State<VideoDropArea> {
  bool _over = false;

  void _play(List<String> paths) {
    setState(() => _over = false);
    final library = VideoScope.of(context).loadedLibrary;
    if (library == null) return;
    final videos = <LibraryFile>[];
    for (final path in paths) {
      if (videos.length >= VideoDropArea.maxDropped) break;
      final name = path.split(Platform.pathSeparator).last;
      final details = FileDetails(name: name);
      if (details.category == FileCategory.videos) {
        videos.add(LibraryFile(Uri.file(path), details));
      }
    }
    if (videos.isEmpty) {
      showMessage(context, 'Drop video files to play them.');
      return;
    }
    unawaited(
      playVideos(context, [
        for (final file in videos) library.resolveFile(file),
      ], continuous: true),
    );
  }

  @override
  Widget build(BuildContext context) {
    final platform = VideoScope.of(context).platform;
    if (platform.android ||
        !(Platform.isLinux || Platform.isWindows || Platform.isMacOS)) {
      return widget.child;
    }
    return DropTarget(
      // A screen above this one must not have its drops taken from it.
      enable: ModalRoute.isCurrentOf(context) ?? true,
      onDragEntered: (_) => setState(() => _over = true),
      onDragExited: (_) => setState(() => _over = false),
      onDragDone: (details) =>
          _play([for (final file in details.files) file.path]),
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          border: _over
              ? Border.all(
                  color: Theme.of(context).colorScheme.primary,
                  width: 3,
                )
              : null,
        ),
        child: widget.child,
      ),
    );
  }
}
