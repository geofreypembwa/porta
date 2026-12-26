import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../audio/audio_services.dart';
import '../audio/domain/audio_track.dart';
import '../documents/domain/document_item.dart';
import '../files/file_details.dart';
import '../library/local_library.dart';
import '../video/domain/video_item.dart';
import '../video/video_services.dart';
import 'audio_preview.dart';
import 'document_preview.dart';
import 'preview.dart';
import 'video_preview.dart';

/// Looks inside [files] at [index], from a list that holds any kind of file.
/// [open], [select] and [menu] do what the list itself would do.
void previewFiles(
  BuildContext context, {
  required List<LibraryFile> files,
  required int index,
  required void Function(LibraryFile file) open,
  void Function(LibraryFile file)? select,
  void Function(LibraryFile file)? menu,
}) {
  final audio = AudioScope.maybeOf(context);
  final video = VideoScope.maybeOf(context);
  unawaited(
    showFilePreview(
      context,
      count: files.length,
      index: index,
      entry: (i) {
        final file = files[i];
        void onOpen() => open(file);
        final onSelect = select == null ? null : () => select(file);
        final onMenu = menu == null ? null : () => menu(file);
        return switch (file.details.category) {
          FileCategory.videos when video != null => videoPreviewEntry(
            VideoItem.fromLibraryFile(file),
            platform: video.platform,
            open: onOpen,
            select: onSelect,
            menu: onMenu,
          ),
          FileCategory.audio when audio != null => audioPreviewEntry(
            AudioTrack.fromLibraryFile(file),
            audio: audio,
            open: onOpen,
            select: onSelect,
            menu: onMenu,
          ),
          FileCategory.images => PreviewEntry(
            name: file.details.name,
            icon: Icons.image_outlined,
            bytes: file.details.byteLength,
            source: () => ImagePreview(file.reference),
            open: onOpen,
            select: onSelect,
            menu: onMenu,
          ),
          _ => documentPreviewEntry(
            DocumentItem.fromLibraryFile(file),
            open: onOpen,
            select: onSelect,
            menu: onMenu,
          ),
        };
      },
    ),
  );
}

/// A picture, decoded no larger than the card needs. Images and Gallery keep
/// hold for selecting; this is for lists that hold every kind of file.
class ImagePreview extends PreviewSource {
  ImagePreview(this.reference);

  final Uri reference;

  @override
  Future<void> load() async {
    if (reference.scheme != 'file') {
      throw const PreviewUnavailable(
        'Only files stored on this device can be previewed.',
      );
    }
  }

  @override
  Widget build(BuildContext context, int step) => Image.file(
    File.fromUri(reference),
    cacheWidth: 1280,
    fit: BoxFit.contain,
    errorBuilder: (_, _, _) =>
        const Center(child: Text('This picture could not be shown.')),
  );
}
