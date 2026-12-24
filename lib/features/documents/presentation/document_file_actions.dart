import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../files/file_actions.dart';
import '../../files/file_sharing.dart';
import '../document_services.dart';
import '../domain/document_item.dart';

/// Why rename, copy and move are unavailable for a document.
const documentNotChangeable =
    'Not available for files opened through the system picker.';

/// The hooks Documents gives the shared rename, copy and move code: what PORTA
/// keeps about a document follows it to its new path, and the library
/// reloads afterwards.
FileActionHost documentActionHost(DocumentServices services) => FileActionHost(
  library: services.loadedLibrary!.library,
  bin: services.bin,
  onOpen: (_) {},
  onChanged: () => unawaited(services.filesChanged()),
  onMoved: services.fileMoved,
  chooseFolder: services.folderChooser,
);

void _tell(BuildContext context, String message) {
  ScaffoldMessenger.maybeOf(context)
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

/// What Android needs to find apps that can open a document. Without it the
/// system would guess from the file alone.
String documentMimeType(String? extension) => switch (extension) {
  'pdf' => 'application/pdf',
  'doc' => 'application/msword',
  'docx' =>
    'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  'xls' => 'application/vnd.ms-excel',
  'xlsx' => 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  'ppt' => 'application/vnd.ms-powerpoint',
  'pptx' =>
    'application/vnd.openxmlformats-officedocument.presentationml.presentation',
  'odt' => 'application/vnd.oasis.opendocument.text',
  'ods' => 'application/vnd.oasis.opendocument.spreadsheet',
  'odp' => 'application/vnd.oasis.opendocument.presentation',
  'rtf' => 'application/rtf',
  'csv' => 'text/csv',
  'tsv' => 'text/tab-separated-values',
  'html' || 'htm' => 'text/html',
  'json' => 'application/json',
  'xml' => 'text/xml',
  'md' || 'markdown' => 'text/markdown',
  'txt' || 'log' => 'text/plain',
  _ => 'application/octet-stream',
};

/// Opens the system share sheet for [items]. The files stay where they are.
Future<bool> shareDocuments(
  BuildContext context,
  List<DocumentItem> items,
) async {
  final shared = await shareFiles([for (final item in items) item.reference]);
  if (!shared && context.mounted) {
    _tell(context, 'PORTA couldn’t open the share sheet.');
  }
  return shared;
}

/// Offers [item] to other apps that can open it.
Future<void> openDocumentWith(BuildContext context, DocumentItem item) async {
  final opened = await openFileWith(
    item.reference,
    mimeType: documentMimeType(item.extension),
  );
  if (!opened && context.mounted) {
    _tell(context, 'No other app on this device can open this document.');
  }
}
