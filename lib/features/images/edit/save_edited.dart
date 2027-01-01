import 'dart:typed_data';
import 'dart:ui' as ui;

import '../../files/file_operations.dart';
import '../../files/file_router.dart';
import '../../library/local_library.dart';
import '../data/image_platform.dart';
import 'image_edits.dart';

class EditSaveFailure implements Exception {
  const EditSaveFailure(this.message);
  final String message;
}

/// `IMG_1.heic` becomes `IMG_1 edited.jpg`. Editing an edited picture does not
/// add the word again.
String editedName(String name, String extension) {
  final dot = name.lastIndexOf('.');
  final stem = (dot > 0 ? name.substring(0, dot) : name).replaceFirst(
    RegExp(r' edited( \(copy( \d+)?\))?$'),
    '',
  );
  return '$stem edited.$extension';
}

/// Writes the edited picture as a new file beside [file] and returns where it
/// is. The original is only read. Photos become JPEG where the system can write
/// it (Android), keeping the date they were taken; everything else is PNG.
Future<Uri> saveEdited({
  required LibraryFile file,
  required ImageFormat format,
  required ui.Image picture,
  required ImageEdits edits,
  required ImagePlatform platform,
}) async {
  final Uint8List bytes;
  final bool jpeg;
  ui.Image? result;
  try {
    result = await renderEdited(picture, edits);
    final photo = const {
      ImageFormat.jpeg,
      ImageFormat.heic,
      ImageFormat.avif,
      ImageFormat.raw,
    }.contains(format);
    Uint8List? encoded;
    if (photo && platform.android) {
      final pixels = await result.toByteData();
      if (pixels != null) {
        encoded = await platform.encodeJpeg(
          pixels.buffer.asUint8List(),
          width: result.width,
          height: result.height,
          source: file.reference,
        );
      }
    }
    jpeg = encoded != null;
    encoded ??= (await result.toByteData(format: ui.ImageByteFormat.png))
        ?.buffer
        .asUint8List();
    if (encoded == null) throw const EditSaveFailure(_failed);
    bytes = encoded;
  } on EditSaveFailure {
    rethrow;
  } on Exception {
    throw const EditSaveFailure(_failed);
  } finally {
    result?.dispose();
  }
  try {
    return await FileOperations.saveNewNextTo(
      file.reference,
      editedName(file.details.name, jpeg ? 'jpg' : 'png'),
      bytes,
    );
  } on FileOperationException catch (error) {
    throw EditSaveFailure(error.message);
  }
}

const _failed =
    'PORTA couldn’t make the edited picture. The original is unchanged.';
