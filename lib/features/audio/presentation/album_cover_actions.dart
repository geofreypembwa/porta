import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../files/file_access.dart';
import '../../files/system_file_picker.dart';
import '../audio_services.dart';
import '../data/audio_store.dart';
import 'audio_common.dart';
import '../../../shared/messages.dart';

/// Whether [bytes] decode as an image Flutter can draw.
Future<bool> decodesAsImage(Uint8List bytes) async {
  try {
    final codec = await ui.instantiateImageCodec(bytes);
    try {
      final frame = await codec.getNextFrame();
      frame.image.dispose();
      return true;
    } finally {
      codec.dispose();
    }
  } on Exception {
    return false;
  }
}

/// Lets the listener pick an image to use as the cover of an album.
///
/// The image is validated, then copied into PORTA's private storage. The
/// chosen file and the album's audio files are never changed.
Future<void> chooseAlbumCover(
  BuildContext context,
  String albumKey, {
  Future<SelectedFile?> Function() pickFile = pickSystemFile,
  Future<bool> Function(Uint8List bytes) decodes = decodesAsImage,
}) async {
  final store = AudioScope.of(context).store;
  final file = await pickFile();
  if (file == null) return;
  try {
    final bytes = await file.access.readAll(maxBytes: AudioStore.maxCoverBytes);
    if (!context.mounted) return;
    if (!await decodes(bytes)) {
      if (context.mounted) {
        showMessage(context, 'That file is not an image PORTA can read.');
      }
      return;
    }
    if (!context.mounted) return;
    await runAudioAction(
      context,
      () => store.setAlbumCover(albumKey, bytes),
      success: 'Album cover changed. Your files are not changed.',
    );
  } on FileReadException {
    if (context.mounted) {
      showMessage(
        context,
        'Cover images must be 8 MB or smaller and readable.',
      );
    }
  } finally {
    await file.releaseSelection?.call();
  }
}

Future<void> resetAlbumCover(BuildContext context, String albumKey) =>
    runAudioAction(
      context,
      () => AudioScope.of(context).store.clearAlbumCover(albumKey),
      success: 'Using the cover from the audio files.',
    );
