import 'dart:io';

import '../device_library/device_library.dart';
import '../files/file_operations.dart';
import '../library/library_view.dart' show LibraryCategory;
import '../library/local_library.dart';
import 'same_files.dart';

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

  /// Sets of files that are byte for byte the same, each with the one worth
  /// keeping first: one in [library]'s favorites or collections, then the
  /// camera's, then the oldest. [truncated] says the phone held more files of
  /// equal size than were compared.
  Future<({List<List<LibraryFile>> sets, bool truncated})> identical(
    LocalLibrary library, {
    bool Function()? stop,
    void Function(int done, int total)? onProgress,
  }) async {
    var truncated = false;
    final List<LibraryFile> files;
    if (wholeStorage) {
      final page = await device!.sameSize();
      truncated = page.hasMore;
      files = [for (final found in page.files) found.file];
    } else {
      files = <Uri, LibraryFile>{
        for (final file in await libraryFiles()) file.reference: file,
      }.values.toList();
    }
    final sets = await findSameFiles<LibraryFile>(
      files.where((file) => FileOperations.canModify(file.reference)),
      size: (file) => file.details.byteLength,
      reference: (file) => file.reference,
      stop: stop,
      onProgress: onProgress,
    );
    final kept = {
      for (final file in library.favorites) file.reference,
      for (final name in library.collections)
        for (final file in library.members(name)) file.reference,
    };
    DateTime modified(LibraryFile file) {
      try {
        return File.fromUri(file.reference).lastModifiedSync();
      } on FileSystemException {
        return DateTime.now();
      }
    }

    int first(LibraryFile a, LibraryFile b) {
      int rank(LibraryFile file) => kept.contains(file.reference)
          ? 0
          : file.reference.path.toLowerCase().contains('/dcim/')
          ? 1
          : 2;
      final byRank = rank(a).compareTo(rank(b));
      if (byRank != 0) return byRank;
      final byAge = modified(a).compareTo(modified(b));
      if (byAge != 0) return byAge;
      final a0 = a.reference.path, b0 = b.reference.path;
      return a0.length != b0.length
          ? a0.length.compareTo(b0.length)
          : a0.compareTo(b0);
    }

    for (final set in sets) {
      set.sort(first);
    }
    return (sets: sets, truncated: truncated);
  }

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
