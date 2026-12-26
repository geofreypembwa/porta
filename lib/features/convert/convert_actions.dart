import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../files/file_operations.dart';
import '../files/file_printing.dart';
import 'document_plans.dart';
import 'pdf_plan.dart';
import '../../shared/messages.dart';
import '../files/saved_message.dart';

const _notChangeable =
    'Not available for files opened through the system picker.';

/// Whether a PDF can be made from the file named [extension]: not for a PDF
/// itself, and only on a phone that can lay the pages out.
bool canConvert(String? extension, {int? byteLength}) {
  if (!canConvertToPdf) return false;
  final kind = ConvertKind.of(extension);
  if (kind == null) return false;
  return byteLength == null || byteLength <= maxConvertBytes;
}

/// Makes a PDF of the file at [reference] and saves it as a new file beside it,
/// named after the original. The original is only read, and no existing file is
/// overwritten. Returns the new file. Throws [PdfConversionException] with a
/// reason for people to read.
Future<Uri> convertToPdf(Uri reference, {required String name}) async {
  if (!FileOperations.canModify(reference)) {
    throw const PdfConversionException(_notChangeable);
  }
  final dot = name.lastIndexOf('.');
  final kind = ConvertKind.of(dot < 0 ? null : name.substring(dot + 1));
  if (kind == null) {
    throw const PdfConversionException(
      'PORTA can’t make a PDF of this type yet.',
    );
  }
  final plan = await planFor(File.fromUri(reference), kind);
  final bytes = await composePdf(plan);
  final stem = dot < 0 ? name : name.substring(0, dot);
  try {
    return await FileOperations.saveNewNextTo(reference, '$stem.pdf', bytes);
  } on FileOperationException catch (error) {
    throw PdfConversionException(error.message);
  }
}

/// Opens Android's print dialog for the file at [reference]. A PDF, picture or
/// text goes straight to the printer; Word, sheets, slides and tables are laid
/// out as a PDF in memory first. Nothing is saved. Returns false when the
/// dialog could not open; throws [PdfConversionException] with a reason when
/// the file could not be laid out.
Future<bool> printDocumentFile(
  Uri reference, {
  required String name,
  required String? extension,
}) async {
  final kind = PrintKind.of(extension);
  if (kind == null) return false;
  if (kind != PrintKind.plan) {
    return printFile(reference, name: name, extension: extension);
  }
  if (!canConvertToPdf || !FileOperations.canModify(reference)) return false;
  final convert = ConvertKind.of(extension);
  if (convert == null) return false;
  final plan = await planFor(File.fromUri(reference), convert);
  return printPlan(plan, name: name);
}

/// Converts [reference] and says what happened. [onSaved] runs with the new
/// file so the caller can refresh its list.
Future<void> runConvertToPdf(
  BuildContext context,
  Uri reference, {
  required String name,
  void Function(Uri saved)? onSaved,
}) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final navigator = Navigator.maybeOf(context);
  showMessage(context, 'Making a PDF…');
  try {
    final saved = await convertToPdf(reference, name: name);
    onSaved?.call(saved);
    sayOpenable(
      messenger,
      navigator,
      'Saved as ${saved.pathSegments.last}',
      saved,
    );
  } on PdfConversionException catch (error) {
    if (context.mounted) showMessage(context, error.message);
  }
}

/// Prints [reference] and says so when it could not.
Future<void> runPrint(
  BuildContext context,
  Uri reference, {
  required String name,
  required String? extension,
}) async {
  try {
    final started = await printDocumentFile(
      reference,
      name: name,
      extension: extension,
    );
    if (!started && context.mounted) {
      showMessage(context, 'PORTA couldn’t open the print dialog.');
    }
  } on PdfConversionException catch (error) {
    if (context.mounted) showMessage(context, error.message);
  }
}
