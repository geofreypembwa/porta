import '../../media/camera_folder.dart';
import 'video_item.dart';

/// Upright videos up to this long are taken for clips.
const maxClipLength = Duration(minutes: 3);

/// Whether [item] is a short upright video, the kind people swipe through.
/// Unknown length or shape means no: a guess needs facts from the file.
bool looksLikeClip(VideoItem item) {
  final width = item.info.displayWidth;
  final height = item.info.displayHeight;
  final length = item.duration;
  return width != null &&
      height != null &&
      length != null &&
      height > width &&
      length <= maxClipLength;
}

/// Where [item] is kept, or empty when that is not known. Files known only from
/// Recent have no folder recorded; their path has it.
String folderPathOf(VideoItem item) =>
    item.folder ??
    (item.reference.isScheme('file')
        ? item.reference.resolve('.').toFilePath()
        : '');

bool wasFilmed(VideoItem item) => isCameraFolder(folderPathOf(item));

/// The clips among [items], newest first. [chosen] is what the person decided
/// about a video, which always wins. What they filmed themselves is Gallery's,
/// and joins only when [camera] is on.
List<VideoItem> clipsAmong(
  Iterable<VideoItem> items, {
  required bool? Function(Uri reference) chosen,
  required bool camera,
}) =>
    [
      for (final item in items)
        if (chosen(item.reference) ??
            (looksLikeClip(item) && (camera || !wasFilmed(item))))
          item,
    ]..sort((a, b) {
      final order = (b.modified ?? DateTime(0)).compareTo(
        a.modified ?? DateTime(0),
      );
      return order != 0 ? order : a.filename.compareTo(b.filename);
    });
