import 'dart:io';

import 'package:flutter/services.dart';

import 'file_access.dart';
import 'file_details.dart';

/// The files a computer asks PORTA to open: the one it was started with
/// (`porta <file>`, which is what the desktop's Open with runs), and those
/// named by later launches, which the running copy is handed.
final launchFiles = LaunchFiles();

class LaunchFiles {
  static const channel = MethodChannel('porta/launch');

  File? _waiting;
  VoidCallback? _onFile;

  /// Keeps the first argument that names a file. One not yet taken is
  /// replaced: the newest request wins.
  void add(List<String> arguments) {
    final file = _firstFile(arguments);
    if (file == null) return;
    _waiting = file;
    _onFile?.call();
  }

  /// Calls [onFile] when a later launch brings a file; null stops that.
  void listen(VoidCallback? onFile) {
    _onFile = onFile;
    channel.setMethodCallHandler(
      onFile == null
          ? null
          : (call) async {
              if (call.method == 'open' && call.arguments is List) {
                add([...(call.arguments as List).whereType<String>()]);
              }
            },
    );
  }

  /// The waiting file, handed out once. Null when there is none.
  Future<SelectedFile?> take() async {
    final file = _waiting;
    _waiting = null;
    if (file == null) return null;
    int? size;
    try {
      size = await file.length();
    } on FileSystemException {
      // The viewer says what is wrong if it cannot be read either.
    }
    return SelectedFile(
      details: FileDetails(name: file.uri.pathSegments.last, byteLength: size),
      access: LocalFileAccess(file.path),
      reference: file.uri,
    );
  }

  static File? _firstFile(List<String> arguments) {
    for (final argument in arguments) {
      final String path;
      try {
        path = argument.startsWith('file:')
            ? Uri.parse(argument).toFilePath()
            : argument;
      } on FormatException {
        continue;
      } on UnsupportedError {
        continue;
      }
      if (path.isEmpty) continue;
      final candidate = File(path);
      if (candidate.existsSync()) return candidate.absolute;
    }
    return null;
  }
}
