import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show ThemeMode;
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/library/local_library.dart';

void main() {
  test('a collection holds 500 files, and Favorites still 100', () async {
    final root = Directory.systemTemp.createTempSync('porta-library-limit-');
    addTearDown(() => root.deleteSync(recursive: true));
    LocalLibrary library() =>
        LocalLibrary(locate: () async => File('${root.path}/library.json'));
    final files = [
      for (var i = 0; i < 501; i++)
        LibraryFile(
          Uri.file('/storage/emulated/0/DCIM/Camera/IMG_$i.jpg'),
          FileDetails(name: 'IMG_$i.jpg', byteLength: 4000000),
        ),
    ];
    final first = library();
    await first.createCollection('All');
    await first.setMembership(
      files.sublist(0, 500),
      collection: 'All',
      include: true,
    );
    await expectLater(
      first.setMembership([files.last], collection: 'All', include: true),
      throwsA(isA<LibraryLimit>()),
    );
    await expectLater(
      first.toggleMember('All', files.last),
      throwsA(isA<LibraryLimit>()),
    );
    await expectLater(
      first.setMembership(files.sublist(0, 101), include: true),
      throwsA(isA<LibraryLimit>()),
    );
    // One at a time goes past the limit of Favorites too.
    await first.createCollection('Some');
    await first.setMembership(
      files.sublist(0, 100),
      collection: 'Some',
      include: true,
    );
    await first.toggleMember('Some', files[100]);
    expect(first.members('Some'), hasLength(101));
    final second = library();
    await second.load();
    expect(second.members('All'), hasLength(500));
  });

  final fixture = LibraryFile(
    Uri.parse('content://provider/document/123'),
    const FileDetails(name: 'Notes.pdf', byteLength: 18),
  );

  test(
    'remembers onboarding, theme, history, favorites and collections',
    () async {
      final folder = await Directory.systemTemp.createTemp(
        'porta-library-test',
      );
      addTearDown(() => folder.delete(recursive: true));
      final file = File.fromUri(folder.uri.resolve('library.json'));
      final library = LocalLibrary(locate: () async => file);
      addTearDown(library.dispose);

      await library.load();
      expect(library.onboarded, isFalse);
      await Future.wait([
        library.finishOnboarding(),
        library.changeTheme(ThemeMode.dark),
        library.record(fixture),
        library.toggleFavorite(fixture),
        library.createCollection('Reading'),
        library.toggleMember('Reading', fixture),
      ]);

      final reopened = LocalLibrary(locate: () async => file);
      addTearDown(reopened.dispose);
      await reopened.load();
      expect(reopened.onboarded, isTrue);
      expect(reopened.mode, ThemeMode.dark);
      expect(reopened.knownFiles.single.reference, fixture.reference);
      expect(reopened.recent.single.details.byteLength, 18);
      expect(reopened.isFavorite(fixture), isTrue);
      expect(reopened.members('Reading').single.reference, fixture.reference);
      await reopened.clearRecent(remember: false);
      await reopened.toggleFavorite(fixture);
      await reopened.deleteCollection('Reading');
      await reopened.record(fixture);
      expect(reopened.knownFiles, isEmpty);
    },
  );

  test('enabling recent history keeps entries already recorded', () async {
    final folder = await Directory.systemTemp.createTemp('porta-library-test');
    addTearDown(() => folder.delete(recursive: true));
    final file = File.fromUri(folder.uri.resolve('library.json'));
    final library = LocalLibrary(locate: () async => file);
    addTearDown(library.dispose);
    await library.load();
    await library.record(fixture);
    expect(library.recent.single.reference, fixture.reference);

    await library.clearRecent(remember: true);
    expect(library.rememberRecent, isTrue);
    expect(library.recent.single.reference, fixture.reference);
  });

  test(
    'reports damaged persistence without deleting the original on load',
    () async {
      final folder = await Directory.systemTemp.createTemp(
        'porta-library-test',
      );
      addTearDown(() => folder.delete(recursive: true));
      final file = await File.fromUri(folder.uri.resolve('library.json'))
          .writeAsString('invalid');
      final library = LocalLibrary(locate: () async => file);
      addTearDown(library.dispose);
      await library.load();
      expect(library.storageUnavailable, isTrue);
      expect(library.knownFiles, isEmpty);
      expect(await file.readAsString(), 'invalid');
    },
  );

  group('durable Android grants', () {
    late Directory folder;
    late File file;
    late Directory blockedTemp;
    late Set<Uri> grants;
    late List<Set<Uri>> prunes;
    late bool rejectCleanup;

    setUp(() async {
      folder = await Directory.systemTemp.createTemp('porta-grants-test');
      file = File.fromUri(folder.uri.resolve('library.json'));
      blockedTemp = Directory('${file.path}.tmp');
      grants = {};
      prunes = [];
      rejectCleanup = false;
    });

    tearDown(() => folder.delete(recursive: true));

    Future<LocalLibrary> open() async {
      final library = LocalLibrary(
        locate: () async => file,
        retainGrant: (uri) async => grants.add(uri) || grants.contains(uri),
        pruneGrants: (keep) async {
          prunes.add({...keep});
          final data = jsonDecode(await file.readAsString()) as Map;
          final collections = data['collections'] as Map;
          final persisted =
              [
                    ...data['recent'] as List,
                    ...data['favorites'] as List,
                    for (final entries in collections.values)
                      ...entries as List,
                  ]
                  .map(
                    (entry) => Uri.parse((entry as Map)['reference'] as String),
                  )
                  .where((uri) => uri.scheme == 'content')
                  .toSet();
          expect(keep, persisted);
          if (rejectCleanup) {
            throw const FileSystemException('test provider failure');
          }
          grants.retainAll(keep);
        },
      );
      addTearDown(library.dispose);
      await library.load();
      return library;
    }

    test('clear, favorites and multiple collections release only the final reference', () async {
      final library = await open();
      await library.record(fixture);
      await library.toggleFavorite(fixture);
      await library.createCollection('Reading');
      await library.createCollection('Archive');
      await library.toggleMember('Reading', fixture);
      await library.toggleMember('Archive', fixture);

      await Future.wait([
        library.clearRecent(remember: false),
        library.toggleFavorite(fixture),
        library.deleteCollection('Reading'),
      ]);
      expect(grants, {fixture.reference});
      await library.toggleMember('Archive', fixture);
      expect(grants, isEmpty);
      expect(prunes.last, isEmpty);
      await library.deleteCollection('Archive');
      await library.reconcileGrants();
      await library.reconcileGrants();
      expect(grants, isEmpty);
      await expectLater(
        library.toggleFavorite(fixture),
        throwsA(LibraryFailure.reselect),
      );
    });

    test('failed write and history clear preserve the previous snapshot across restart', () async {
      final library = await open();
      await library.finishOnboarding();
      await library.record(fixture);
      final oldSnapshot = await file.readAsString();
      final pruneCount = prunes.length;
      await blockedTemp.create();
      await expectLater(
        library.changeTheme(ThemeMode.dark),
        throwsA(LibraryFailure.save),
      );
      await expectLater(
        library.clearRecent(remember: false),
        throwsA(LibraryFailure.save),
      );
      expect(library.mode, ThemeMode.system);
      expect(library.rememberRecent, isTrue);
      expect(library.recent.single.reference, fixture.reference);
      expect(library.storageUnavailable, isTrue);
      expect(await file.readAsString(), oldSnapshot);
      expect(prunes, hasLength(pruneCount));
      expect(grants, {fixture.reference});

      final restarted = await open();
      await restarted.reconcileGrants();
      expect(restarted.onboarded, isTrue);
      expect(restarted.rememberRecent, isTrue);
      expect(restarted.recent.single.reference, fixture.reference);
      expect(grants, {fixture.reference});
      await blockedTemp.delete();
      await library.clearRecent(remember: false);
      expect(grants, isEmpty);
    });

    test(
      'failed grant release preserves committed state and can be retried',
      () async {
        final library = await open();
        await library.record(fixture);
        rejectCleanup = true;
        await expectLater(
          library.clearRecent(remember: false),
          throwsA(LibraryFailure.cleanup),
        );
        expect(library.grantCleanupFailed, isTrue);
        expect(library.storageUnavailable, isFalse);
        expect(library.rememberRecent, isFalse);
        expect(library.recent, isEmpty);
        expect(grants, {fixture.reference});
        final restarted = await open();
        expect(restarted.rememberRecent, isFalse);
        expect(restarted.recent, isEmpty);

        rejectCleanup = false;
        await restarted.reconcileGrants();
        expect(grants, isEmpty);
        await library.clearRecent();
        expect(library.grantCleanupFailed, isFalse);
      },
    );

    test(
      'failed record never revokes saved access and later prunes the orphan',
      () async {
        final library = await open();
        await library.record(fixture);
        final other = LibraryFile(
          Uri.parse('content://provider/document/456'),
          const FileDetails(name: 'Other.pdf'),
        );
        await blockedTemp.create();
        await expectLater(library.record(other), throwsA(LibraryFailure.save));
        expect(library.recent.single.reference, fixture.reference);
        expect(grants, {fixture.reference, other.reference});
        await blockedTemp.delete();
        await library.changeTheme(ThemeMode.dark);
        expect(grants, {fixture.reference});
      },
    );

    test(
      'batch membership is deduplicated and failed write leaves history intact',
      () async {
        final library = await open();
        await library.record(fixture);
        await library.setMembership([fixture, fixture], include: true);
        expect(library.favorites, hasLength(1));
        await blockedTemp.create();
        await expectLater(
          library.removeRecent(fixture.reference),
          throwsA(LibraryFailure.save),
        );
        expect(library.recent, hasLength(1));
        expect(grants, {fixture.reference});
        await blockedTemp.delete();
        await library.removeRecent(fixture.reference);
        expect(library.recent, isEmpty);
        expect(grants, {fixture.reference});
        await library.setMembership([fixture, fixture], include: false);
        expect(grants, isEmpty);
      },
    );

    test('a saved reference prevents cleanup during recent eviction', () async {
      final library = await open();
      await library.record(fixture);
      await library.toggleFavorite(fixture);
      for (var index = 0; index < 40; index++) {
        await library.record(
          LibraryFile(
            Uri.parse('content://provider/document/recent$index'),
            FileDetails(name: 'Recent$index.pdf'),
          ),
        );
      }
      expect(library.recent, hasLength(40));
      expect(
        library.recent.any((entry) => entry.reference == fixture.reference),
        isFalse,
      );
      expect(grants, contains(fixture.reference));
      await library.toggleFavorite(fixture);
      expect(grants, isNot(contains(fixture.reference)));
    });
  });
}
