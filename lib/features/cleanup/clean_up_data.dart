import 'dart:io';

import '../device_library/device_library.dart';
import '../files/file_operations.dart';
import '../library/library_view.dart' show LibraryCategory;
import '../library/local_library.dart';
import '../media/camera_folder.dart';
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

/// How many files a card would offer, and their size.
typedef Gain = ({int files, int bytes});

Gain gainOf(List<LibraryFile> files) => (
  files: files.length,
  bytes: files.fold(0, (sum, file) => sum + (file.details.byteLength ?? 0)),
);

/// The phone and the memory card files can be moved to.
typedef CardTarget = ({String phone, String card, String name});

const _chatPackages = {
  'com.whatsapp': 'WhatsApp',
  'com.whatsapp.w4b': 'WhatsApp Business',
  'org.telegram.messenger': 'Telegram',
  'org.telegram.messenger.web': 'Telegram',
  'org.thoughtcrime.securesms': 'Signal',
  'com.facebook.orca': 'Messenger',
  'com.viber.voip': 'Viber',
  'com.snapchat.android': 'Snapchat',
  'com.discord': 'Discord',
};

const _chatFolders = [
  'WhatsApp',
  'WhatsApp Business',
  'Telegram',
  'Signal',
  'Viber',
  'Messenger',
  'Snapchat',
  'Discord',
];

/// The chat app whose folder the file at [path] is in, or null.
String? chatApp(String path) {
  final folders = path.split('/')..removeLast();
  final android = folders.indexOf('Android');
  if (android >= 0) {
    // Only media is ever listed, and a folder there is named after its app.
    return folders.length > android + 2 && folders[android + 1] == 'media'
        ? _chatPackages[folders[android + 2]]
        : null;
  }
  for (final folder in folders) {
    for (final app in _chatFolders) {
      if (folder.toLowerCase() == app.toLowerCase()) return app;
    }
  }
  return null;
}

/// Where Clean up looks: all shared storage when Android lets PORTA read it,
/// and otherwise only the files PORTA's libraries hold.
class CleanUpData {
  const CleanUpData({this.device, required this.libraryFiles});

  /// How many of the largest files are listed at once.
  static const listed = 100;

  /// The most pages of the index read for one list, 500 files each.
  static const _mostPages = 20;

  final DeviceLibrary? device;

  /// Every file in PORTA's libraries, loading them first.
  final Future<List<LibraryFile>> Function() libraryFiles;

  bool get wholeStorage => device?.access == DeviceAccess.granted;

  /// Where files can be moved to make room: a memory card that can be written
  /// to, and only where PORTA can read all of the storage.
  CardTarget? get card {
    if (!wholeStorage) return null;
    final volumes = device!.mountedVolumes;
    final phone = volumes.where((v) => v.primary && v.rootUri != null);
    final card = volumes.where(
      (v) => !v.primary && v.removable && !v.readOnly && v.rootUri != null,
    );
    if (phone.isEmpty || card.isEmpty) return null;
    String path(Uri uri) => uri.toFilePath().replaceFirst(RegExp(r'/$'), '');
    return (
      phone: path(phone.first.rootUri!),
      card: path(card.first.rootUri!),
      name: card.first.name,
    );
  }

  /// The folders whose own files take the most room, biggest first.
  Future<List<FolderUse>> folders() async {
    if (wholeStorage) return device!.folders();
    final sums = <String, (int, int)>{};
    for (final file in <Uri, LibraryFile>{
      for (final file in await libraryFiles()) file.reference: file,
    }.values) {
      final size = file.details.byteLength ?? 0;
      if (size <= 0 || !FileOperations.canModify(file.reference)) continue;
      final folder = File.fromUri(file.reference).parent.path;
      final (bytes, files) = sums[folder] ?? (0, 0);
      sums[folder] = (bytes + size, files + 1);
    }
    return [
      for (final MapEntry(:key, value: (bytes, files)) in sums.entries)
        FolderUse(key, bytes: bytes, files: files),
    ]..sort((a, b) => b.bytes.compareTo(a.bytes));
  }

  /// The files right in the folder at [path], biggest first.
  Future<List<LibraryFile>> folder(String path) async => _deletable(
    wholeStorage
        ? await _indexed(order: 'size', parent: path, more: (_) => true)
        : [
            for (final file in await libraryFiles())
              if (file.reference.isScheme('file') &&
                  File.fromUri(file.reference).parent.path == path)
                file,
          ],
  ).bySize();

  /// What chat apps have kept, biggest first, of one [app] or of all. Only
  /// where PORTA reads all of the storage.
  Future<List<LibraryFile>> chatMedia({String? app}) async {
    if (!wholeStorage) return const [];
    return _deletable([
      for (final term in [
        'android/media',
        for (final name in _chatFolders) name.toLowerCase(),
      ])
        for (final file in await _indexed(
          order: 'size',
          folder: term,
          more: (_) => true,
        ))
          if (file.reference.isScheme('file'))
            if (chatApp(file.reference.toFilePath()) case final found?)
              if (app == null || found == app) file,
    ]).bySize();
  }

  /// Sets of files that are byte for byte the same, each with the one worth
  /// keeping first: one in [library]'s favorites or collections, then as
  /// [compareWorthKeeping] says. [truncated] says the phone held more files of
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
      final mine = kept.contains(a.reference);
      if (mine != kept.contains(b.reference)) return mine ? -1 : 1;
      return compareWorthKeeping(
        a.reference,
        b.reference,
        modified(a),
        modified(b),
      );
    }

    for (final set in sets) {
      set.sort(first);
    }
    return (sets: sets, truncated: truncated);
  }

  /// Bytes by kind of the files PORTA's libraries hold, for where Android
  /// cannot say.
  Future<Map<String, int>> kindBytes() async {
    final bytes = <String, int>{};
    for (final file in <Uri, LibraryFile>{
      for (final file in await libraryFiles()) file.reference: file,
    }.values) {
      final kind = FileKind.of(file).name;
      bytes[kind] = (bytes[kind] ?? 0) + (file.details.byteLength ?? 0);
    }
    return bytes;
  }

  /// The biggest files PORTA can delete, of one [kind] or of all.
  /// [volume], a storage's root folder, keeps to that storage.
  Future<List<LibraryFile>> largest(FileKind? kind, {String? volume}) async =>
      _deletable(
        wholeStorage
            ? await _indexed(
                order: 'size',
                kind: kind?.name,
                volume: volume,
                limit: listed,
              )
            : [
                for (final file in await libraryFiles())
                  if (kind == null || FileKind.of(file) == kind) file,
              ],
      ).bySize().take(listed).toList();

  /// What is in Download, [oldest] first or biggest first. [installers]
  /// keeps only app packages.
  Future<List<LibraryFile>> downloads({
    bool oldest = false,
    bool installers = false,
  }) async {
    final List<LibraryFile> found;
    if (wholeStorage) {
      final uri = device!.internalVolume?.downloadsUri;
      if (uri == null) return const [];
      final folder = uri.toFilePath().replaceFirst(RegExp(r'/$'), '');
      found = [
        for (final file in await _indexed(
          order: oldest ? 'oldest' : 'size',
          folder: folder,
          extension: installers ? 'apk' : null,
          more: (_) => true,
        ))
          // The index matches any part of a path, so "Download-old" too.
          if (file.reference.toFilePath().startsWith('$folder/')) file,
      ];
    } else {
      final inDownloads = RegExp(r'/downloads?/', caseSensitive: false);
      found = [
        for (final file in await libraryFiles())
          if (inDownloads.hasMatch(file.reference.path) &&
              (!installers || file.details.name.toLowerCase().endsWith('.apk')))
            file,
      ];
    }
    final files = _deletable(found);
    return oldest ? files.byAge() : files.bySize();
  }

  /// Screenshots and recordings of the screen.
  Future<List<LibraryFile>> screenshots({bool oldest = false}) async {
    final order = oldest ? 'oldest' : 'size';
    final found = wholeStorage
        ? [
            // They say so in the folder, the name or both.
            ...await _indexed(
              order: order,
              folder: 'screen',
              more: (_) => true,
            ),
            ...await _indexed(order: order, query: 'screen', more: (_) => true),
          ]
        : await libraryFiles();
    final files = _deletable([
      for (final file in found)
        if (file.reference.isScheme('file') &&
            const {
              FileKind.images,
              FileKind.videos,
            }.contains(FileKind.of(file)) &&
            isScreenCapture(
              file.details.name,
              File.fromUri(file.reference).parent.path,
            ))
          file,
    ]);
    return oldest ? files.byAge() : files.bySize();
  }

  /// Files with nothing in them. Hidden markers such as `.nomedia` are empty
  /// on purpose, so they are left out.
  Future<List<LibraryFile>> empty() async => _deletable(
    wholeStorage
        ? await _indexed(
            order: 'smallest',
            more: (last) => last.details.byteLength == 0,
          )
        : await libraryFiles(),
    emptyOnly: true,
  );

  /// Files from the index. [more] says, from the last file so far, whether
  /// the next page is wanted too.
  Future<List<LibraryFile>> _indexed({
    required String order,
    String query = '',
    String? kind,
    String? folder,
    String? parent,
    String? volume,
    String? extension,
    int limit = 500,
    bool Function(LibraryFile last)? more,
  }) async {
    final found = <LibraryFile>[];
    for (var pages = 0; pages < _mostPages; pages++) {
      final page = await device!.page(
        query: query,
        kind: kind,
        volume: volume,
        order: order,
        offset: found.length,
        folder: folder,
        parent: parent,
        extension: extension,
        limit: limit,
      );
      found.addAll([for (final file in page.files) file.file]);
      if (more == null || !page.hasMore || page.files.isEmpty) break;
      if (!more(found.last)) break;
    }
    return found;
  }

  /// [files] once each, only those PORTA can delete and that are there.
  List<LibraryFile> _deletable(
    List<LibraryFile> files, {
    bool emptyOnly = false,
  }) => {
    for (final file in files)
      if ((emptyOnly
              ? file.details.byteLength == 0 &&
                    !file.details.name.startsWith('.')
              : (file.details.byteLength ?? 0) > 0) &&
          FileOperations.canModify(file.reference) &&
          File.fromUri(file.reference).existsSync() &&
          // The size listed may be older than the file.
          (!emptyOnly || File.fromUri(file.reference).lengthSync() == 0))
        file.reference: file,
  }.values.toList();
}

extension on List<LibraryFile> {
  List<LibraryFile> bySize() => this
    ..sort(
      (a, b) =>
          (b.details.byteLength ?? 0).compareTo(a.details.byteLength ?? 0),
    );

  List<LibraryFile> byAge() {
    DateTime age(LibraryFile file) {
      try {
        return File.fromUri(file.reference).lastModifiedSync();
      } on FileSystemException {
        return DateTime.now();
      }
    }

    final ages = {for (final file in this) file.reference: age(file)};
    return this
      ..sort((a, b) => ages[a.reference]!.compareTo(ages[b.reference]!));
  }
}
