import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../bin/bin.dart';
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
    Bin? bin,
  }) : notes = notes ?? DocumentNotes(),
       thumbnails = thumbnails ?? DocumentThumbnails(),
       bin = bin ?? Bin() {
    store.isAway = this.bin.isBinned;
    this.bin.follow(
      BinFollower(
        onForgotten: (reference) async {
          await store.forgetReference(reference);
          await this.notes.forgetReference(reference);
        },
        onRestored: (original, restored) async {
          if (restored != original) {
            await store.replaceReference(
              original,
              restored,
              name: restored.pathSegments.last,
            );
            await this.notes.replaceReference(original, restored);
          }
          unawaited(_library?.reload());
        },
      ),
    );
  }

  static Future<DocumentServices> start({Bin? bin}) async {
    final store = DocumentStore.persistent();
    await store.load();
    final notes = DocumentNotes.persistent();
    await notes.load();
    return DocumentServices(store: store, notes: notes, bin: bin);
  }

  /// Services without persistence, for tests and fallback start-up.
  factory DocumentServices.inMemory({
    DocumentThumbnails? thumbnails,
    Bin? bin,
  }) => DocumentServices(
    store: DocumentStore(),
    thumbnails: thumbnails,
    bin: bin,
  );

  final DocumentStore store;

  /// Highlights and notes kept beside PDFs.
  final DocumentNotes notes;
  final DocumentThumbnails thumbnails;

  /// Where deleted files wait, shared by every workspace.
  final Bin bin;
  DocumentLibrary? _library;

  /// Session-only state.
  DocumentWorkspace workspace = DocumentWorkspace.library;
  int libraryTab = 0;
  String? exploreFolder;
  final workspaceChanges = ValueNotifier<int>(0);

  DocumentLibrary library({
    required LocalLibrary library,
    DeviceLibrary? device,
  }) {
    bin.device ??= device;
    return _library ??= DocumentLibrary(
      store: store,
      library: library,
      device: device,
    );
  }

  DocumentLibrary? get loadedLibrary => _library;

  /// Tests answer the destination question of Copy to and Move to with this.
  Future<String?> Function(BuildContext context)? folderChooser;

  /// Documents PORTA renamed or moved since the library last looked.
  final _gone = <String>{};

  /// A document PORTA renamed or moved: what is kept about it follows the file
  /// and Android's index is told the old path is gone.
  void fileMoved(Uri from, Uri to) {
    final name = to.pathSegments.isEmpty ? null : to.pathSegments.last;
    unawaited(store.replaceReference(from, to, name: name).catchError((_) {}));
    unawaited(notes.replaceReference(from, to).catchError((_) {}));
    if (from.scheme == 'file') _gone.add(from.toFilePath());
  }

  /// After PORTA changed files: tells Android's index, so lists and counts do
  /// not wait for the next scan, and reloads the library.
  Future<void> filesChanged() async {
    final library = _library;
    if (library == null) return;
    final gone = _gone.toList();
    _gone.clear();
    final device = library.device;
    if (device != null) {
      try {
        await device.forget(gone);
        await device.refresh();
      } on Exception {
        // The next scan corrects the index.
      }
    }
    await library.reload();
  }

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
