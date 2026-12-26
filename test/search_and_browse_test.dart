import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:porta/features/audio/data/json_file.dart';
import 'package:porta/features/device_library/device_library_screen.dart';
import 'package:porta/features/library/browse_preferences.dart';
import 'package:porta/features/search/search_history.dart';

void main() {
  group('SearchHistory', () {
    test('keeps newest first, ignores duplicates and short words', () {
      final history = SearchHistory();
      history
        ..record('a')
        ..record('invoice')
        ..record('holiday')
        ..record('INVOICE');
      expect(history.entries, ['INVOICE', 'holiday']);
    });

    test('is limited, removable and clearable', () {
      final history = SearchHistory();
      for (var i = 0; i < SearchHistory.maxEntries + 5; i++) {
        history.record('search $i');
      }
      expect(history.entries, hasLength(SearchHistory.maxEntries));
      expect(history.entries.first, 'search ${SearchHistory.maxEntries + 4}');
      var notified = 0;
      history.addListener(() => notified++);
      history.remove(history.entries.first);
      expect(history.entries, hasLength(SearchHistory.maxEntries - 1));
      history.clear();
      expect(history.entries, isEmpty);
      expect(notified, 2);
      history.clear();
      expect(notified, 2, reason: 'clearing nothing is not a change');
    });

    test('suggests earlier searches by prefix before other matches', () {
      final history = SearchHistory()
        ..record('tax return')
        ..record('return policy')
        ..record('holiday');
      expect(history.suggestions('ret'), ['return policy', 'tax return']);
      expect(history.suggestions(''), history.entries);
      expect(history.suggestions('zzz'), isEmpty);
    });
  });

  group('BrowsePreferences', () {
    late Directory directory;
    setUp(
      () => directory = Directory.systemTemp.createTempSync('porta_browse'),
    );
    tearDown(() => directory.deleteSync(recursive: true));

    JsonFile file() => JsonFile(
      () async => File('${directory.path}/browse.json'),
      maxBytes: 4096,
    );

    test('saves the sort and view and restores them', () async {
      final saved = BrowsePreferences(file());
      await saved.update(sort: 'largest', grid: true);
      expect(saved.sort, 'largest');
      final restored = BrowsePreferences(file());
      await restored.load();
      expect(restored.sort, 'largest');
      expect(restored.descending, isTrue, reason: 'largest first');
      expect(restored.grid, isTrue);
      await restored.update(sort: 'largest', descending: false);
      final turned = BrowsePreferences(file());
      await turned.load();
      expect(turned.descending, isFalse);
    });

    test(
      'a choice saved before orders could be turned means the same',
      () async {
        for (final (sort, descending) in [
          ('newest', true),
          ('largest', true),
          ('type', false),
          ('name', false),
        ]) {
          File('${directory.path}/browse.json')
              .writeAsStringSync('{"sort":"$sort","grid":false}');
          final preferences = BrowsePreferences(file());
          await preferences.load();
          expect(preferences.sort, sort);
          expect(preferences.descending, descending, reason: sort);
        }
      },
    );

    test('remembers the order of a list outside the sections', () async {
      final saved = BrowsePreferences(file());
      await saved.setOrder('haven', 'size', false);
      await saved.update(sort: 'largest');
      final restored = BrowsePreferences(file());
      await restored.load();
      expect(restored.orderFor('haven'), ('size', false));
      await restored.reset();
      expect(restored.orderFor('haven'), isNull);
    });

    test('ignores unknown sorts and damaged files', () async {
      File('${directory.path}/browse.json').writeAsStringSync('{"sort":"x"');
      final preferences = BrowsePreferences(file());
      await preferences.load();
      expect(preferences.sort, 'name');
      await preferences.update(sort: 'nonsense');
      expect(preferences.sort, 'name');
    });

    test('reset returns to Name order in a list', () async {
      final preferences = BrowsePreferences();
      await preferences.update(sort: 'type', grid: true);
      await preferences.reset();
      expect(preferences.sort, 'name');
      expect(preferences.grid, isFalse);
    });
  });

  test('format filters follow the chosen category', () {
    expect(searchFormats('images'), contains('png'));
    expect(searchFormats('audio'), contains('flac'));
    expect(searchFormats('documents'), contains('pdf'));
    expect(searchFormats(null), contains('pdf'));
    expect(searchFormats('images'), isNot(contains('pdf')));
  });
}
