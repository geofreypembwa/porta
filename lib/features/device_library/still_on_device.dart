import 'dart:io';

/// Whether a file listed before, but not in an index that a scan is still
/// filling, should stay listed: it is in no left-out folder and still exists.
Future<bool> stillOnDevice(Uri reference, List<String> excluded) async {
  if (!reference.isScheme('file')) return false;
  final path = reference.toFilePath();
  if (excluded.any((folder) => path.startsWith('$folder/'))) return false;
  try {
    return await File.fromUri(reference).exists();
  } on FileSystemException {
    return false;
  }
}
