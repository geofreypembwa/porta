import 'package:material_ui/material_ui.dart';

import '../../images/image_thumbnail.dart';
import '../../video/presentation/clip_cover.dart';
import '../domain/gallery_item.dart';

/// A photo's or a clip's thumbnail, filling its space.
class GalleryCover extends StatelessWidget {
  const GalleryCover({super.key, required this.item});

  final GalleryItem item;

  @override
  Widget build(BuildContext context) => switch (item.clip) {
    final clip? => ClipCover(clip: clip),
    null => ImageThumbnail(file: item.file, version: item.photo?.signature),
  };
}
