import 'package:porta/features/files/file_details.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/features/audio/audio_services.dart';
import 'package:porta/features/continue/continue_actions.dart';
import 'package:porta/features/continue/continue_card.dart';
import 'package:porta/features/continue/continue_entries.dart';
import 'package:porta/features/continue/continue_screen.dart';
import 'package:porta/features/continue/continue_settings_screen.dart';
import 'package:porta/features/documents/document_services.dart';
import 'package:porta/features/documents/domain/document_item.dart';
import 'package:porta/features/library/local_library.dart';
import 'package:porta/features/video/video_services.dart';

final _talk = Uri.file('/books/Talk.mp3');
final _trip = Uri.file('/movies/Trip.mp4');
final _report = Uri.file('/docs/Report.pdf');

void main() {
  late AudioServices audio;
  late VideoServices video;
  late DocumentServices documents;
  late List<LibraryFile> opened;
  late ContinueActions actions;

  setUp(() {
    audio = AudioServices.inMemory();
    video = VideoServices.inMemory();
    documents = DocumentServices.inMemory();
    opened = [];
    actions = ContinueActions(
      source: ContinueSource(audio: audio, video: video, documents: documents),
      open: (file) async => opened.add(file),
    );
  });

  Future<void> saved() async {
    await audio.store.savePosition(_talk, const Duration(minutes: 12));
    await video.store.savePosition(
      _trip,
      const Duration(minutes: 20),
      const Duration(minutes: 80),
    );
    await documents.store.savePosition(
      _report,
      ReadingPosition(
        unit: PositionUnit.page,
        index: 6,
        total: 12,
        updated: DateTime(2026),
        name: 'Report.pdf',
      ),
    );
  }

  Future<void> show(WidgetTester tester, Widget child) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);
    await saved();
    await tester.pumpWidget(MaterialApp(home: child));
    await tester.pumpAndSettle();
  }

  /// The Undo message closes by itself, and only then is anything forgotten.
  Future<void> undoRunsOut(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 9));
    await tester.pumpAndSettle();
  }

  Finder cross(String title) => find.byTooltip('Remove $title from Continue');

  Future<void> menu(WidgetTester tester, String title) async {
    await tester.longPress(find.text(title));
    await tester.pumpAndSettle();
  }

  testWidgets('a card has its menu by long press', (tester) async {
    await show(tester, ContinueScreen(actions: actions));
    await menu(tester, 'Trip');
    for (final label in [
      'Resume',
      'Start over',
      'Remove from Continue',
      'Mark as watched',
      'File information',
    ]) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('Report.pdf'));
    await tester.pumpAndSettle();
    expect(find.text('Remove from Continue'), findsOneWidget);
    expect(find.text('Mark as watched'), findsNothing);
  });

  testWidgets('Remove can be undone, and otherwise forgets the place', (
    tester,
  ) async {
    await show(tester, ContinueScreen(actions: actions));
    final before = video.store.position(_trip)!.savedAt;
    await menu(tester, 'Trip');
    await tester.tap(find.text('Remove from Continue'));
    await tester.pumpAndSettle();
    expect(cross('Trip'), findsNothing);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(cross('Trip'), findsOneWidget);
    expect(video.store.position(_trip)!.savedAt, before);

    await menu(tester, 'Trip');
    await tester.tap(find.text('Remove from Continue'));
    await tester.pumpAndSettle();
    await undoRunsOut(tester);
    expect(video.store.position(_trip), isNull);
    expect(documents.store.position(_report), isNotNull);
  });

  testWidgets('a video watched again during Undo keeps its place', (
    tester,
  ) async {
    await show(tester, ContinueScreen(actions: actions));
    await menu(tester, 'Trip');
    await tester.tap(find.text('Remove from Continue'));
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await video.store.savePosition(
      _trip,
      const Duration(minutes: 7),
      const Duration(minutes: 80),
    );
    await undoRunsOut(tester);
    expect(video.store.position(_trip), isNotNull);
  });

  testWidgets('no watching cards while places are not remembered', (
    tester,
  ) async {
    await show(tester, ContinueScreen(actions: actions));
    expect(cross('Trip'), findsOneWidget);
    await video.store.updateSettings({'savePositions': false});
    await tester.pumpAndSettle();
    expect(cross('Trip'), findsNothing);
    expect(cross('Report.pdf'), findsOneWidget);
  });

  testWidgets('the cross removes a card at once, with Undo', (tester) async {
    await show(tester, ContinueScreen(actions: actions));
    await tester.tap(cross('Report.pdf'));
    await tester.pumpAndSettle();
    expect(find.text('Report.pdf'), findsNothing);
    expect(find.text('Resume'), findsNothing);
    await undoRunsOut(tester);
    expect(documents.store.position(_report), isNull);
  });

  testWidgets('a section See all reaches the other kinds', (tester) async {
    ContinueHost.actions = actions;
    addTearDown(() => ContinueHost.actions = null);
    final own = ContinueActions(
      source: ContinueSource(documents: documents),
      open: (_) async {},
    );
    await show(
      tester,
      Scaffold(
        body: ContinueSection(kind: ContinueKind.reading, actions: own),
      ),
    );
    await tester.tap(find.text('See all'));
    await tester.pumpAndSettle();
    expect(find.text('Trip'), findsNothing);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Watching'));
    await tester.pumpAndSettle();
    expect(find.text('Trip'), findsOneWidget);
  });

  testWidgets('one screen chooses where each kind appears', (tester) async {
    await tester.pumpWidget(
      AudioScope(
        services: audio,
        child: VideoScope(
          services: video,
          child: DocumentScope(
            services: documents,
            child: const MaterialApp(home: ContinueSettingsScreen()),
          ),
        ),
      ),
    );
    // Watching is the only row that names Videos.
    await tester.tap(find.text('Home and Videos'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Videos only').last);
    await tester.pumpAndSettle();
    expect(actions.source.showsOnHome(ContinueKind.watching), isFalse);
    expect(video.store.settings.continueRow, isTrue);
    expect(actions.source.showsOnHome(ContinueKind.reading), isTrue);
    await tester.tap(find.text('Show Continue'));
    await tester.pumpAndSettle();
    expect(ContinueKind.values.any(actions.source.showsOnHome), isFalse);
    expect(audio.store.continueRow || documents.store.resumeCard, isFalse);
    expect(find.text('Off'), findsNWidgets(3));
    await tester.tap(find.text('Show Continue'));
    await tester.pumpAndSettle();
    expect(ContinueKind.values.every(actions.source.showsOnHome), isTrue);
    expect(video.store.settings.continueRow, isTrue);
  });

  testWidgets('Clear all asks, and clears only the filter shown', (
    tester,
  ) async {
    await show(tester, ContinueScreen(actions: actions));
    await tester.tap(find.widgetWithText(ChoiceChip, 'Reading'));
    await tester.pumpAndSettle();
    expect(find.byType(ContinueCard), findsOneWidget);
    await tester.tap(find.text('Clear all'));
    await tester.pumpAndSettle();
    expect(find.text('Clear all reading?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.byType(ContinueCard), findsOneWidget);

    await tester.tap(find.text('Clear all'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Clear all'));
    await tester.pumpAndSettle();
    await undoRunsOut(tester);
    expect(documents.store.position(_report), isNull);
    expect(video.store.position(_trip), isNotNull);
    expect(audio.store.position(_talk), isNotNull);
  });

  testWidgets('Start over forgets the place and opens the file', (
    tester,
  ) async {
    await show(tester, ContinueScreen(actions: actions));
    await menu(tester, 'Report.pdf');
    await tester.tap(find.text('Start over'));
    await tester.pumpAndSettle();
    expect(documents.store.position(_report), isNull);
    expect(opened.single.reference, _report);
  });

  testWidgets('a section row shows only its own kind', (tester) async {
    await show(
      tester,
      Scaffold(
        body: ContinueSection(kind: ContinueKind.reading, actions: actions),
      ),
    );
    expect(find.text('Continue reading'), findsOneWidget);
    expect(find.byType(ContinueCard), findsOneWidget);
    expect(find.text('Report.pdf'), findsOneWidget);
    await tester.tap(find.text('See all'));
    await tester.pumpAndSettle();
    expect(find.byType(ContinueScreen), findsOneWidget);
    expect(find.text('Trip'), findsNothing);
  });

  testWidgets('a row card fits twice the text size on a small phone', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(320, 700)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2)),
          child: Scaffold(
            body: ContinueRow(
              actions: actions,
              entries: [
                ContinueEntry(
                  kind: ContinueKind.reading,
                  file: LibraryFile(_report, const FileDetails(name: 'a.pdf')),
                  title: 'A very long name of a report that needs two lines',
                  detail: 'Page 7 of 12, a long way through the whole report',
                  progress: 0.5,
                  updated: DateTime(2026),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('cards fit large text on a narrow phone', (tester) async {
    await show(
      tester,
      MediaQuery(
        data: const MediaQueryData(
          size: Size(320, 700),
          textScaler: TextScaler.linear(2),
        ),
        child: ContinueScreen(actions: actions),
      ),
    );
    expect(tester.takeException(), isNull);
  });
}
