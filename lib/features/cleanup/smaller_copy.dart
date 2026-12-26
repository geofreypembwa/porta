import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../shared/messages.dart';
import '../files/file_access.dart';
import '../files/file_router.dart';
import '../files/system_file_picker.dart';
import '../images/data/image_platform.dart';
import '../images/tools/save_copy.dart';
import '../images/viewer_image.dart';
import '../library/local_library.dart';
import '../pdf/pdf_tools_sheet.dart';

const _pictures = {'jpg', 'jpeg', 'png', 'webp', 'bmp', 'heic', 'heif', 'avif'};

String _extension(LibraryFile file) =>
    file.details.name.split('.').last.toLowerCase();

/// Whether PORTA has a tool that makes a smaller copy of [file]: photos (not
/// GIF, which would stop moving) and PDFs.
bool canShrink(LibraryFile file) {
  final extension = _extension(file);
  return extension == 'pdf' || _pictures.contains(extension);
}

/// What the original has that its smaller copy does not, said before the
/// original is deleted.
String copyLoses(LibraryFile file) => _extension(file) == 'pdf'
    ? 'The copy is made of pictures of the pages: its text cannot be selected '
          'or searched, and links and notes are gone.'
    : 'The copy is not the same picture: it may have fewer pixels and lower '
          'quality, and it does not say where it was taken. Camera details, a '
          'motion photo’s movement and see-through areas can be lost.';

/// Runs the PDF tool or Images' "Save a copy" on [file], which is only read.
/// Where the copy is, or null when none was saved.
Future<Uri?> saveSmallerCopy(
  BuildContext context,
  LibraryFile file, {
  required ImagePlatform platform,
}) async {
  if (_extension(file) == 'pdf') {
    return makeSmallerPdf(context, file.reference);
  }
  SelectedFile? opened;
  try {
    opened = await reopenFile(file.reference, file.details);
    final route = opened == null ? null : await routeFile(opened);
    if (route is! ImageRoute) throw ImageOpenProblem.unknown;
    final picture = await loadViewerImage(opened!, route.format);
    // A copy of a moving picture would be its first frame only.
    final codec = await ui.instantiateImageCodec(
      await opened.access.readAll(maxBytes: maxImageBytes),
    );
    final moving = codec.frameCount > 1;
    codec.dispose();
    if (moving) {
      if (context.mounted) {
        showMessage(context, 'This picture moves, so a copy would stop it.');
      }
      return null;
    }
    final longest = picture.width > picture.height
        ? picture.width
        : picture.height;
    final shown = picture.reduced ? 4096 / longest : 1.0;
    if (!context.mounted) return null;
    final choice = await chooseCopy(
      context,
      width: (picture.width * shown).round(),
      height: (picture.height * shown).round(),
      canWriteJpeg: platform.android,
    );
    if (choice == null) return null;
    final decoded = await decodedPicture(picture.provider);
    try {
      return await saveCopy(
        file: file,
        picture: decoded,
        choice: choice,
        platform: platform,
      );
    } finally {
      decoded.dispose();
    }
  } on CopyFailure catch (failure) {
    if (context.mounted) showMessage(context, failure.message);
  } on ImageOpenProblem catch (problem) {
    if (context.mounted) showMessage(context, problem.message);
  } on Exception {
    if (context.mounted) showMessage(context, 'PORTA couldn’t open this file.');
  } finally {
    await opened?.releaseSelection?.call();
  }
  return null;
}
