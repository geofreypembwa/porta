import 'dart:async';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../files/file_access.dart';
import '../files/system_file_picker.dart';
import '../library/local_library.dart';

class ImageThumbnail extends StatefulWidget {
  const ImageThumbnail({super.key, required this.file});

  final LibraryFile file;

  @override
  State<ImageThumbnail> createState() => ImageThumbnailState();
}

class ImageThumbnailState extends State<ImageThumbnail> {
  ui.Image? _image;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    SelectedFile? selected;
    ui.ImmutableBuffer? buffer;
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    try {
      selected = await reopenFile(widget.file.reference, widget.file.details);
      if (!mounted || selected == null) return;
      final bytes = await selected.access.readAll(maxBytes: 2 * 1024 * 1024);
      if (!mounted || bytes.isEmpty) return;
      buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      if (!mounted || descriptor.width * descriptor.height > 16000000) return;
      final wide = descriptor.width >= descriptor.height;
      codec = await descriptor.instantiateCodec(
        targetWidth: wide ? descriptor.width.clamp(1, 320) : null,
        targetHeight: wide ? null : descriptor.height.clamp(1, 320),
      );
      final frame = await codec.getNextFrame();
      if (!mounted) {
        frame.image.dispose();
        return;
      }
      setState(() => _image = frame.image);
    } on Exception {
      // A thumbnail is optional. Full viewing uses the normal file route.
    } finally {
      codec?.dispose();
      descriptor?.dispose();
      buffer?.dispose();
      try {
        await selected?.releaseSelection?.call();
      } on Exception {
        // The native picker retains ownership of its original file.
      }
    }
  }

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Theme.of(context).colorScheme.surfaceContainerHighest,
    child: _image == null
        ? const Center(child: Icon(Icons.image_outlined))
        : ClipRect(
            child: RawImage(image: _image, fit: BoxFit.cover),
          ),
  );
}
