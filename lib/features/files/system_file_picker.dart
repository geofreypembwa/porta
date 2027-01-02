import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';

import '../library/local_library.dart' show LibraryFile;
import 'file_access.dart';
import 'file_details.dart';
import 'launch_file.dart';

const _androidPicker = MethodChannel('porta/file_picker');
final _volumeEvents = StreamController<void>.broadcast();
final _defaultHandlerRegistered = <bool>[false];

Stream<void> get storageVolumeChanges {
  if (Platform.isAndroid && !_defaultHandlerRegistered[0]) {
    _defaultHandlerRegistered[0] = true;
    listenForSharedFiles(null);
  }

  return _volumeEvents.stream;
}

/// Takes the playback notification away once nothing is left to play. The
/// audio plugin cannot do it itself while PORTA is open.
Future<void> closePlaybackNotification() async {
  try {
    await _androidPicker.invokeMethod<void>('closePlaybackNotification');
  } on PlatformException {
    // The notification stays until PORTA closes.
  } on MissingPluginException {
    // Not on Android.
  }
}

Future<bool> requestNotificationPermission() async {
  if (!Platform.isAndroid) return true;
  return await _androidPicker.invokeMethod<bool>(
        'requestNotificationPermission',
      ) ??
      false;
}

Future<SelectedFile?> pickSystemFile() async {
  if (Platform.isAndroid) {
    final selection = await _androidPicker.invokeMapMethod<String, Object?>(
      'pickFile',
    );
    return selection == null ? null : _androidSelection(selection);
  }

  final file = await openFile();
  if (file == null) return null;
  int? size;
  try {
    size = await file.length();
  } on FileSystemException {
    // Selection can succeed when size cannot be determined.
  }
  return SelectedFile(
    details: FileDetails(
      name: _nameOrFallback(file.name),
      byteLength: size,
      mimeType: file.mimeType,
    ),
    access: LocalFileAccess(file.path),
    reference: File(file.path).absolute.uri,
  );
}

SelectedFile _androidSelection(Map<String, Object?> selection) {
  final uri = selection['uri'] as String;
  return SelectedFile(
    details: FileDetails(
      name: _nameOrFallback(selection['name'] as String?),
      byteLength: selection['byteLength'] as int?,
      mimeType: selection['mimeType'] as String?,
    ),
    access: _AndroidDocumentAccess(uri),
    reference: selection['temporary'] == true ? null : Uri.parse(uri),
    releaseSelection: () async {
      try {
        await _androidPicker.invokeMethod<void>('releaseSelection', {
          'uri': uri,
        });
      } on PlatformException {
        // The activity or its channel may already have been destroyed.
      }
    },
  );
}

Future<List<LibraryFile>> pickSystemFiles() async {
  if (Platform.isAndroid) {
    final entries = await _androidPicker
        .invokeListMethod<Map<Object?, Object?>>('pickFiles');
    return [
      for (final entry in entries ?? const <Map<Object?, Object?>>[])
        LibraryFile(
          Uri.parse(entry['uri'] as String),
          FileDetails(
            name: _nameOrFallback(entry['name'] as String?),
            byteLength: entry['byteLength'] as int?,
            mimeType: entry['mimeType'] as String?,
          ),
        ),
    ];
  }
  final files = await openFiles();
  return [
    for (final file in files.take(100))
      LibraryFile(
        File(file.path).absolute.uri,
        FileDetails(name: file.name, mimeType: file.mimeType),
      ),
  ];
}

Future<void> closeSystemFileBatch() async {
  if (Platform.isAndroid) await _androidPicker.invokeMethod<void>('closeBatch');
}

Future<SelectedFile?> pickDownloadsFile() async {
  if (!Platform.isAndroid) return pickSystemFile();
  final selection = await _androidPicker.invokeMapMethod<String, Object?>(
    "pickFile",
    {"downloads": true},
  );
  return selection == null ? null : _androidSelection(selection);
}

Future<SelectedFile?> takeSharedFile() async {
  if (!Platform.isAndroid) return null;
  final selection = await _androidPicker.invokeMapMethod<String, Object?>(
    'takeSharedFile',
  );
  return selection == null ? null : _androidSelection(selection);
}

void listenForSharedFiles(VoidCallback? onFile) {
  if (Platform.isLinux || Platform.isWindows) launchFiles.listen(onFile);
  if (!Platform.isAndroid) return;
  _defaultHandlerRegistered[0] = true;
  _androidPicker.setMethodCallHandler((call) async {
    if (call.method == 'sharedFileAvailable') onFile?.call();
    if (call.method == 'storageVolumesChanged') _volumeEvents.add(null);
  });
}

/// Picks a playlist or plain UTF-8 text document up to [maxBytes] on any
/// platform. Returns its filename, decoded text, and local filesystem path
/// when available (`file://` or desktop), or null when canceled.
Future<({String name, String text, String? playlistPath})?>
pickPlaylistTextFile({int maxBytes = 4 * 1024 * 1024}) async {
  if (Platform.isAndroid) {
    final selection = await pickSystemFile();
    if (selection == null) return null;
    try {
      final bytes = await selection.access.readAll(maxBytes: maxBytes);
      final text = utf8.decode(bytes);
      final path = selection.reference?.isScheme('file') == true
          ? selection.reference!.toFilePath()
          : null;
      return (name: selection.details.name, text: text, playlistPath: path);
    } on FileReadException catch (failure) {
      throw FormatException(
        failure.failure == FileReadFailure.tooLarge
            ? 'Playlist file is too large.'
            : 'Playlist file could not be read.',
      );
    } finally {
      await selection.releaseSelection?.call();
    }
  }
  final file = await openFile(
    acceptedTypeGroups: const [
      XTypeGroup(label: 'Playlists', extensions: ['m3u', 'm3u8']),
    ],
  );
  if (file == null) return null;
  if (await File(file.path).length() > maxBytes) {
    throw const FormatException('Playlist file is too large.');
  }
  final text = await File(file.path).readAsString();
  return (name: file.name, text: text, playlistPath: file.path);
}

/// Saves UTF-8 text via the system save dialog on Android or desktop. Returns
/// true when saved, false when canceled, and throws on write errors.
Future<bool> saveTextDocument({
  required String suggestedName,
  required List<String> extensions,
  required String mimeType,
  required String contents,
}) async {
  if (Platform.isAndroid) {
    return await _androidPicker.invokeMethod<bool>('createTextFile', {
          'suggestedName': suggestedName,
          'mimeType': mimeType,
          'contents': contents,
        }) ??
        false;
  }
  final location = await getSaveLocation(
    suggestedName: suggestedName,
    acceptedTypeGroups: [
      XTypeGroup(label: 'Playlists', extensions: extensions),
    ],
  );
  if (location == null) return false;
  await File(location.path).writeAsString(contents, flush: true);
  return true;
}

Future<SelectedFile?> reopenFile(Uri uri, FileDetails details) async {
  if (uri.scheme == 'file' && !Platform.isAndroid) {
    final path = uri.toFilePath();
    return SelectedFile(
      details: details,
      access: LocalFileAccess(path),
      reference: uri,
    );
  }
  if (!Platform.isAndroid || !['content', 'file'].contains(uri.scheme)) {
    return null;
  }
  final selection = await _androidPicker.invokeMapMethod<String, Object?>(
    'reopenFile',
    {'uri': uri.toString()},
  );
  return selection == null ? null : _androidSelection(selection);
}

Future<bool> retainFile(Uri uri) async {
  if (uri.scheme == 'file') return true;
  if (uri.scheme != 'content' || !Platform.isAndroid) return false;
  return await _androidPicker.invokeMethod<bool>('retainFile', {
        'uri': uri.toString(),
      }) ??
      false;
}

String _nameOrFallback(String? name) =>
    name == null || name.trim().isEmpty ? 'Unnamed file' : name;

/// Another app's file, as Android gives it to PORTA.
@visibleForTesting
FileAccess androidDocumentAccess(String uri) => _AndroidDocumentAccess(uri);

class _AndroidDocumentAccess
    implements FileAccess, PlayableFileAccess, DocumentPathAccess {
  const _AndroidDocumentAccess(this.uri);

  final String uri;

  @override
  Future<MediaLease> openMedia() async {
    try {
      final fd = await _androidPicker.invokeMethod<int>('openMedia', {
        'uri': uri,
      });
      if (fd == null) {
        throw const FileReadException(FileReadFailure.inaccessible);
      }
      return MediaLease(
        'fd://$fd',
        release: () =>
            _androidPicker.invokeMethod<void>('closeMedia', {'fd': fd}),
      );
    } on PlatformException {
      throw const FileReadException(FileReadFailure.inaccessible);
    }
  }

  @override
  Future<Uint8List> readPrefix(int length) async {
    try {
      return (await _androidPicker.invokeMethod<Uint8List>('readPrefix', {
        'uri': uri,
        'limit': length,
      }))!;
    } on PlatformException {
      throw const FileReadException(FileReadFailure.inaccessible);
    }
  }

  @override
  Future<DocumentPathLease> openDocumentPath() =>
      _stage('stagePdf', maxBytes: 256 * 1024 * 1024);

  @override
  Future<Uint8List> readAll({required int maxBytes}) async {
    // Match MainActivity's bound for ordinary staged reads. Android rejects
    // the requested limit itself when it is larger, even for a tiny document.
    const androidStageLimit = 24 * 1024 * 1024;
    final limit = maxBytes > androidStageLimit ? androidStageLimit : maxBytes;
    final temporary = await _stage('stageFile', maxBytes: limit);
    try {
      return await LocalFileAccess(temporary.path).readAll(maxBytes: limit);
    } finally {
      await temporary.release?.call();
    }
  }

  Future<DocumentPathLease> _stage(
    String method, {
    required int maxBytes,
  }) async {
    try {
      final path = await _androidPicker.invokeMethod<String>(method, {
        'uri': uri,
        'limit': maxBytes,
      });
      if (path == null) {
        throw const FileReadException(FileReadFailure.inaccessible);
      }
      return DocumentPathLease(
        path,
        release: () async {
          try {
            await File(path).delete();
          } on FileSystemException {
            // The app cache is reclaimable. Preserve the original read outcome.
          }
        },
      );
    } on PlatformException catch (error) {
      throw FileReadException(
        error.code == 'too_large'
            ? FileReadFailure.tooLarge
            : FileReadFailure.inaccessible,
      );
    }
  }
}

Future<void> pruneFileGrants(Iterable<Uri> references) async {
  if (!Platform.isAndroid) return;
  await _androidPicker.invokeMethod<void>('pruneGrants', {
    'keep': references.map((uri) => uri.toString()).toList(),
  });
}
