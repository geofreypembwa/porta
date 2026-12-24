import 'package:material_ui/material_ui.dart';

import '../device_library/device_library.dart';
import '../library/local_library.dart';
import 'data/document_library.dart';
import 'data/document_notes.dart';
import 'data/document_store.dart';
import 'presentation/document_thumbnails.dart';

enum DocumentWorkspace { library, explore }

/// The application-wide Documents objects: one store and, once needed, one
/// library. Workspace choice, tab and Explore folder are remembered only in
/// memory, so every new PORTA session opens Documents on Library.
class DocumentServices {
  DocumentServices({
    required this.store,
    DocumentNotes? notes,
    DocumentThumbnails? thumbnails,
  }) : notes = notes ?? DocumentNotes(),
       thumbnails = thumbnails ?? DocumentThumbnails();

  static Future<DocumentServices> start() async {
    final store = DocumentStore.persistent();
    await store.load();
    final notes = DocumentNotes.persistent();
    await notes.load();
    return DocumentServices(store: store, notes: notes);
  }

  /// Services without persistence, for tests and fallback start-up.
  factory DocumentServices.inMemory({DocumentThumbnails? thumbnails}) =>
      DocumentServices(store: DocumentStore(), thumbnails: thumbnails);

  final DocumentStore store;

  /// Highlights and notes kept beside PDFs.
  final DocumentNotes notes;
  final DocumentThumbnails thumbnails;
  DocumentLibrary? _library;

  /// Session-only state.
  DocumentWorkspace workspace = DocumentWorkspace.library;
  int libraryTab = 0;
  String? exploreFolder;
  final workspaceChanges = ValueNotifier<int>(0);

  DocumentLibrary library({
    required LocalLibrary library,
    DeviceLibrary? device,
  }) => _library ??= DocumentLibrary(
    store: store,
    library: library,
    device: device,
  );

  DocumentLibrary? get loadedLibrary => _library;

  /// Shows [folder] in Explore, for Locate in storage.
  void locate(String folder) {
    workspace = DocumentWorkspace.explore;
    exploreFolder = folder;
    workspaceChanges.value++;
  }

  void dispose() {
    _library?.dispose();
    thumbnails.dispose();
    notes.dispose();
    store.dispose();
    workspaceChanges.dispose();
  }
}

class DocumentScope extends InheritedWidget {
  const DocumentScope({
    super.key,
    required this.services,
    required super.child,
  });

  final DocumentServices services;

  static DocumentServices of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DocumentScope>()!.services;

  /// The services, without making [context] depend on the scope. Viewers use
  /// this from `initState`, so they never register as dependents.
  static DocumentServices? read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<DocumentScope>()?.services;

  @override
  bool updateShouldNotify(DocumentScope oldWidget) =>
      services != oldWidget.services;
}
