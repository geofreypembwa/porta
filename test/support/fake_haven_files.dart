import 'dart:typed_data';

import 'package:porta/features/bin/bin.dart';
import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/haven/haven_files.dart';
import 'package:porta/features/haven/haven_item.dart';

import 'test_file_access.dart';

/// Haven's files without a disk, which a widget test cannot wait for.
class FakeHavenFiles extends HavenFiles {
  FakeHavenFiles() : super(bin: Bin());

  final kept = <HavenItem>[];
  final out = <String>[];
  bool folderGone = false;

  @override
  List<HavenItem> get items => List.of(kept);
  @override
  bool get loaded => true;

  void add(String name, {int bytes = 10}) => kept.add(
    HavenItem(
      id: name,
      name: name,
      addedAt: DateTime(2026),
      original: Uri.file('/old/$name'),
      bytes: bytes,
    ),
  );

  @override
  Future<HavenItem> moveIn(
    Uri reference, {
    void Function(double done)? onProgress,
    HavenCancel? cancel,
    DateTime? now,
  }) async {
    add(reference.pathSegments.last);
    notifyListeners();
    return kept.last;
  }

  @override
  Future<Uri> moveOut(
    HavenItem item, {
    String? folder,
    void Function(double done)? onProgress,
    HavenCancel? cancel,
  }) async {
    if (folderGone && folder == null) {
      throw const HavenMoveFailure('No folder.', folderGone: true);
    }
    kept.remove(item);
    out.add('${folder ?? '/old'}/${item.name}');
    notifyListeners();
    return Uri.file(out.last);
  }

  @override
  Future<void> deleteForGood(HavenItem item) async {
    kept.remove(item);
    notifyListeners();
  }

  @override
  Future<SelectedFile> open(HavenItem item) async => SelectedFile(
    details: item.details,
    access: TestFileAccess(Uint8List.fromList('hello there'.codeUnits)),
    private: true,
  );
}
