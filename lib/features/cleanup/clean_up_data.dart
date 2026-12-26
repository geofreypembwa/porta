import 'dart:io';

import '../device_library/device_library.dart';
import '../files/file_operations.dart';
import '../library/library_view.dart' show LibraryCategory;
import '../library/local_library.dart';

/// The kinds Clean up counts. The first four are PORTA's libraries; [other]
/// is known only to Android's file index.
enum FileKind {
  images('Images'),
  videos('Videos'),
  audio('Audio'),
  documents('Documents'),
  other('Other files');

  const FileKind(this.label);

  final String label;

  static FileKind of(LibraryFile file) => switch (LibraryCategory.of(file)) {
    LibraryCategory.images => images,
    LibraryCategory.videos => videos,
    LibraryCategory.audio => audio,
    LibraryCategory.documents => documents,
  };
}

/// Where Clean up looks: all shared storage when Android lets PORTA read it,
/// and otherwise only the files PORTA's libraries hold.
class CleanUpData {
  const CleanUpData({this.device, required this.libraryFiles});

  /// How many of the largest files are listed at once.
  static const listed = 100;

  final DeviceLibrary? device;

  /// Every file in PORTA's libraries, loading them first.
  final Future<List<LibraryFile>> Function() libraryFiles;

  bool get wholeStorage => device?.access == DeviceAccess.granted;

  /// The biggest files PORTA can delete, of one [kind] or of all.
  Future<List<LibraryFile>> largest(FileKind? kind) async {
    final List<LibraryFile> files;
    if (wholeStorage) {
      final page = await device!.page(
        query: '',
        kind: kind?.name,
        volume: null,
        order: 'size',
        offset: 0,
        limit: listed,
      );
      files = [for (final found in page.files) found.file];
    } else {
      final known = <Uri, LibraryFile>{
        for (final file in await libraryFiles())
          if (kind == null || FileKind.of(file) == kind) file.reference: file,
      };
      files = known.values.toList()
        ..sort(
          (a, b) =>
              (b.details.byteLength ?? 0).compareTo(a.details.byteLength ?? 0),
        );
    }
    return files
        .where(
          (file) =>
              (file.details.byteLength ?? 0) > 0 &&
              FileOperations.canModify(file.reference) &&
              File.fromUri(file.reference).existsSync(),
        )
        .take(listed)
        .toList();
  }
}
