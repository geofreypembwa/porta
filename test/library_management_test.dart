import 'package:flutter_test/flutter_test.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/library/local_library.dart';

LibraryFile file(String name) => LibraryFile(
  Uri.file('/storage/$name'),
  FileDetails(name: name, byteLength: 10),
);

void main() {
  test('renames a collection and keeps order and files', () async {
    final library = LocalLibrary();
    addTearDown(library.dispose);
    await library.createCollection('One');
    await library.createCollection('Two');
    await library.createCollection('Three');
    await library.toggleMember('Two', file('a.txt'));
    await library.renameCollection('Two', '  Reading list ');
    expect(library.collections, ['One', 'Reading list', 'Three']);
    expect(library.members('Reading list').single.details.name, 'a.txt');
    expect(library.members('Two'), isEmpty);

    await expectLater(
      library.renameCollection('One', 'Three'),
      throwsA(isA<LibraryLimit>()),
    );
    await expectLater(
      library.renameCollection('One', '  '),
      throwsA(isA<LibraryLimit>()),
    );
    await expectLater(
      library.renameCollection('Missing', 'X'),
      throwsA(isA<LibraryLimit>()),
    );
    await library.renameCollection('One', 'One');
    expect(library.collections.first, 'One');
  });

  test(
    'replaceReference retargets recent, favorites and collections',
    () async {
      final library = LocalLibrary();
      addTearDown(library.dispose);
      final old = file('old.pdf');
      final other = file('other.pdf');
      await library.record(old);
      await library.record(other);
      await library.toggleFavorite(old);
      await library.createCollection('Work');
      await library.toggleMember('Work', old);

      final renamed = file('new.pdf');
      await library.replaceReference(old.reference, renamed);

      expect(library.recent.map((f) => f.details.name), [
        'other.pdf',
        'new.pdf',
      ]);
      expect(library.favorites.single.details.name, 'new.pdf');
      expect(library.members('Work').single.details.name, 'new.pdf');
      expect(
        library.knownFiles.any((f) => f.reference == old.reference),
        isFalse,
      );
    },
  );

  test('removeReference forgets a deleted file everywhere', () async {
    final library = LocalLibrary();
    addTearDown(library.dispose);
    final gone = file('gone.txt');
    final kept = file('kept.txt');
    await library.record(gone);
    await library.record(kept);
    await library.toggleFavorite(gone);
    await library.createCollection('Box');
    await library.toggleMember('Box', gone);
    await library.removeReference(gone.reference);
    expect(library.knownFiles.map((f) => f.details.name), ['kept.txt']);
    expect(library.members('Box'), isEmpty);
    expect(library.collections, ['Box']);
  });
}
