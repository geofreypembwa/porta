import 'file_details.dart';
import 'file_router.dart';

String fileRouteMessage(FileDetails file, FileRoute? route) => switch (route) {
  ImageRoute(:final format) => 'Detected ${format.label} image.',
  MediaRoute(:final format) => 'Detected ${format.label} media.',
  PdfRoute() => 'Detected PDF document.',
  ClipRoute(:final kind) => 'Detected ${kind.label}.',
  BookRoute(:final kind) => 'Detected ${kind.label} ${kind.noun}.',
  ArchiveRoute(:final kind) => 'Detected ${kind.label}.',
  SpreadsheetRoute(:final delimited) =>
    delimited ? 'Detected delimited text table.' : 'Detected Excel workbook.',
  OfficeRoute(:final kind) => 'Detected ${kind.label} document.',
  OfficeProblemRoute(:final issue) => issue.message,
  TextRoute(:final format) => '${format.label} document.',
  MetadataRoute(issue: FileIssue.invalidPdf) =>
    'This file does not have a recognizable PDF header.',
  MetadataRoute(issue: FileIssue.invalidMedia) =>
    'The file does not match a supported media signature.',
  MetadataRoute(issue: FileIssue.empty) => 'This file is empty.',
  MetadataRoute(issue: FileIssue.invalidImage) =>
    'The file does not match a supported image signature.',
  MetadataRoute(issue: FileIssue.inaccessible) =>
    'This file could not be read. Choose it again or try another file.',
  MetadataRoute(issue: FileIssue.unsupported) =>
    file.category == null
        ? 'Unsupported file type. PORTA shows its details and raw contents.'
        : 'Preview unavailable. PORTA shows its details and raw contents.',
  null => 'Checking file type…',
};

const pickerErrorMessage = 'Couldn’t open the file picker. Try again.';
const savedFileErrorMessage =
    'This file is no longer accessible. Choose it again with the system picker.';
const openFileErrorMessage =
    'This file could not be opened. Choose it again or try another file.';
