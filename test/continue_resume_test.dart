import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/app/porta_app.dart';
import 'package:porta/features/documents/document_services.dart';
import 'package:porta/features/documents/data/document_store.dart' as documents;
import 'package:porta/features/documents/domain/document_item.dart';
import 'package:porta/features/documents/reading_tracker.dart';
import 'package:porta/features/video/data/video_store.dart';

import 'video_test.dart' show Harness, clip, settle;

final _file = Uri.parse('file:///library/book.pdf');
final _other = Uri.parse('file:///library/other.pdf');

/// Opens [reference] as a viewer would and returns the places it was sent to.
Future<List<int>> _open(
  WidgetTester tester,
  documents.DocumentStore store,
  Uri reference,
) async {
  final jumps = <int>[];
  final tracker = ReadingTracker.forStore(store, reference, 'book.pdf', 10);
  addTearDown(tracker.close);
  late BuildContext context;
  await tester.pumpWidget(
    MaterialApp(
      key: UniqueKey(),
      home: Scaffold(
        body: Builder(
          builder: (c) {
            context = c;
            return const SizedBox();
          },
        ),
      ),
    ),
  );
  tracker.offerResume(context, (position) => jumps.add(position.index));
  await tester.pumpAndSettle();
  return jumps;
}

void main() {
  late documents.DocumentStore store;

  Future<void> saved() async {
    store = documents.DocumentStore();
    for (final reference in [_file, _other]) {
      await store.savePosition(
        reference,
        ReadingPosition(
          unit: PositionUnit.page,
          index: 3,
          total: 9,
          updated: DateTime(2026),
        ),
      );
    }
  }

  testWidgets('a Continue card goes straight there and can start over', (
    tester,
  ) async {
    await saved();
    ReadingTracker.resumeNext(_file);
    final jumps = await _open(tester, store, _file);
    expect(jumps, [3]);
    expect(find.text('Resumed at page 4 of 9.'), findsOneWidget);
    await tester.tap(find.text('Start over'));
    expect(jumps, [3, 0]);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('it does so even when the setting says from the beginning', (
    tester,
  ) async {
    await saved();
    await store.setResume(documents.ResumeMode.beginning);
    ReadingTracker.resumeNext(_file);
    expect(await _open(tester, store, _file), [3]);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('the request is for one opening only', (tester) async {
    await saved();
    ReadingTracker.resumeNext(_file);
    // Another file opens first: it is asked as usual and ends the request.
    expect(await _open(tester, store, _other), isEmpty);
    expect(await _open(tester, store, _file), isEmpty);
    expect(find.text('Resume'), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('tapping a Home card opens the document at its place', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 900);
    addTearDown(tester.view.reset);
    final folder = Directory.systemTemp.createTempSync('porta-continue');
    addTearDown(() => folder.deleteSync(recursive: true));
    final file = File(
      '${folder.path}/notes.txt',
    )..writeAsStringSync([for (var i = 1; i <= 400; i++) 'line $i'].join('\n'));
    final services = DocumentServices.inMemory();
    await services.store.savePosition(
      file.uri,
      ReadingPosition(
        unit: PositionUnit.line,
        index: 200,
        total: 400,
        updated: DateTime(2026),
        name: 'notes.txt',
      ),
    );
    await tester.pumpWidget(
      PortaApp(pickFile: () async => null, documents: services),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('notes.txt').first);
    for (var i = 0; i < 20 && find.text('Start over').evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 300));
    }
    expect(find.text('Start over'), findsOneWidget);
    expect(find.textContaining('Resumed at'), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
  });

  group('videos', () {
    final movie = clip('movie.mp4');

    Future<Harness> watched(String mode) async {
      final h = Harness();
      await h.store.updateSettings({'resume': mode});
      await h.store.savePosition(
        movie.reference,
        const Duration(minutes: 7),
        const Duration(minutes: 20),
      );
      return h;
    }

    for (final mode in ResumeMode.values) {
      test(
        'a Continue card resumes at once when the setting is $mode',
        () async {
          final h = await watched(mode.name);
          h.playback.resumeNext(movie.reference);
          await h.playback.playItems([movie]);
          await settle();
          expect(h.playback.pendingResume, isNull);
          expect(h.playback.resumedAt, const Duration(minutes: 7));
          expect(h.playback.playing, isTrue);
          expect(h.session.seeks.last, const Duration(minutes: 7));
        },
      );
    }

    test('the request ends with the next video loaded', () async {
      final h = await watched('ask');
      h.playback.resumeNext(movie.reference);
      await h.playback.playItems([clip('other.mp4')]);
      await settle();
      expect(h.playback.resumedAt, isNull);
      await h.playback.playItems([movie]);
      await settle();
      expect(h.playback.pendingResume, const Duration(minutes: 7));
    });
  });
}
