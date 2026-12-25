import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../files/file_action_list.dart';
import '../../files/file_actions.dart';
import '../document_services.dart';
import '../domain/document_item.dart';
import 'document_list_view.dart';

/// What the shared file actions need to know about Documents.
FileActionHost documentActionHost(DocumentServices services) => FileActionHost(
  library: services.loadedLibrary?.library,
  bin: services.bin,
  onChanged: () => unawaited(services.filesChanged()),
  chooseFolder: services.folderChooser,
  known: () => [
    for (final item in services.loadedLibrary?.items ?? const <DocumentItem>[])
      item.file,
  ],
);

/// The shared file actions for [item], with what Documents knows better.
FileActions documentFileActions(BuildContext context, DocumentItem item) {
  final services = DocumentScope.of(context);
  final actions = fileActions(context, [
    item.file,
  ], documentActionHost(services));
  if (actions.containsKey(FileAction.openWith)) {
    actions[FileAction.openWith] = () => openWithOrSay(
      context,
      item.reference,
      mimeType: documentMimeType(item.extension),
    );
  }
  if (item.folder case final folder?) {
    actions[FileAction.locate] = () async {
      services.locate(folder);
      Navigator.of(context).popUntil(
        (route) =>
            route.settings.name == documentsWorkspaceRoute || route.isFirst,
      );
      return true;
    };
  }
  actions[FileAction.info] = () async {
    await showDocumentInfo(context, item);
    return true;
  };
  return actions;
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
