import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/features/documents/data/document_store.dart';
import 'package:porta/features/documents/domain/document_item.dart';
import 'package:porta/features/documents/reading_tracker.dart';

void main() {
  testWidgets('the resume prompt hides by itself', (tester) async {
    final store = DocumentStore();
    final file = Uri.file('/docs/book.pdf');
    await store.savePosition(
      file,
      ReadingPosition(
        unit: PositionUnit.page,
        index: 10,
        total: 23,
        updated: DateTime(2026),
        name: 'book.pdf',
      ),
    );
    final tracker = ReadingTracker.forStore(store, file, 'book.pdf', 10);
    addTearDown(tracker.close);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => tracker.offerResume(context, (_) {}),
              child: const Text('go'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Continue from Page 11 of 23?'), findsOneWidget);
    expect(find.text('Resume'), findsOneWidget);

    await tester.pump(const Duration(seconds: 9));
    await tester.pumpAndSettle();
    expect(
      find.text('Continue from Page 11 of 23?'),
      findsNothing,
      reason: 'a message with an action must still go away on its own',
    );
  });

  test('every snack bar with an action opts out of staying on screen', () {
    // In this Flutter, a SnackBar with an action stays until dismissed unless
    // `persist: false` is given, so it never hides by itself.
    final offenders = <String>[];
    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final source = entity.readAsStringSync();
      var from = 0;
      while (true) {
        final start = source.indexOf('SnackBar(', from);
        if (start < 0) break;
        from = start + 1;
        if (start > 0 && RegExp(r'\w').hasMatch(source[start - 1])) continue;
        var depth = 0;
        var end = start + 'SnackBar'.length;
        for (; end < source.length; end++) {
          if (source[end] == '(') depth++;
          if (source[end] == ')' && --depth == 0) break;
        }
        final block = source.substring(start, end);
        if (block.contains('action:') && !block.contains('persist: false')) {
          offenders.add(
            '${entity.path}:${source.substring(0, start).split('\n').length}',
          );
        }
      }
    }
    expect(offenders, isEmpty, reason: 'add persist: false to these');
  });
}
