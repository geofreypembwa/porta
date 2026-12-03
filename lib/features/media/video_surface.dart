import 'package:media_kit_video/media_kit_video.dart';

/// A playback session that can draw its video into a Flutter texture.
abstract interface class VideoSurfaceSource {
  VideoController? get surface;
}
