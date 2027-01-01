import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../archives/archive_screen.dart';
import '../documents/books/book_screen.dart';
import '../documents/document_screen.dart';
import '../media/clip_screen.dart';
import '../documents/spreadsheet/spreadsheet_screen.dart';
import '../images/image_viewer_screen.dart';
import '../media/audio_player_screen.dart';
import '../media/video_player_screen.dart';
import '../office/office_package.dart';
import '../office/office_screen.dart';
import '../pdf/pdf_screen.dart';
import 'any_file_screen.dart';
import 'file_access.dart';
import 'file_route_message.dart';
import 'file_router.dart';

Widget? viewerFor(
  FileRoute route,
  SelectedFile selected,
  Future<SelectedFile?> Function() pickSubtitle,
) => switch (route) {
  ImageRoute(:final format) => ImageViewerScreen(
    file: selected,
    format: format,
  ),
  MediaRoute(:final format) when format.video => VideoFileScreen(
    file: selected,
    format: format,
    pickSubtitle: pickSubtitle,
  ),
  MediaRoute(:final format) => AudioPlayerScreen(
    file: selected,
    format: format,
  ),
  PdfRoute() => PdfScreen(file: selected),
  // Only Android has a player for these.
  ClipRoute(:final kind) =>
    defaultTargetPlatform == TargetPlatform.android
        ? ClipScreen(file: selected, kind: kind)
        : AnyFileScreen(
            file: selected,
            reason: '${kind.label}. PORTA can play it on Android only.',
          ),
  BookRoute(:final kind) => BookScreen(file: selected, kind: kind),
  ArchiveRoute(:final kind) => ArchiveScreen(file: selected, kind: kind),
  SpreadsheetRoute(:final delimited) => SpreadsheetScreen(
    file: selected,
    delimited: delimited,
  ),
  OfficeRoute(kind: OfficeKind.workbook) => SpreadsheetScreen(file: selected),
  TextRoute(:final format) => DocumentScreen(file: selected, format: format),
  OfficeRoute(:final document?) => OfficeScreen(
    file: selected.details,
    document: document,
    reference: selected.reference,
  ),
  MetadataRoute(issue: FileIssue.inaccessible) => null,
  // Anything else still opens: its details, and its text or bytes.
  OfficeRoute() || OfficeProblemRoute() || MetadataRoute() => AnyFileScreen(
    file: selected,
    reason: fileRouteMessage(selected.details, route),
  ),
};
