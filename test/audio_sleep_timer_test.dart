import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:porta/features/audio/domain/audio_track.dart';
import 'package:porta/features/files/file_details.dart';

import 'audio_eq_sheet_test.dart' show open, song;

Future<void> openSleep(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Sleep timer'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('the quick buttons start the timer at once', (tester) async {
    final (:audio, players: _, sheet: _) = await open(tester);
    await openSleep(tester);
    expect(find.text('Stop music after'), findsOneWidget);
    for (final minutes in [15, 30, 45, 60]) {
      expect(find.byKey(ValueKey('sleep-$minutes')), findsOneWidget);
    }
    await tester.tap(find.byKey(const ValueKey('sleep-45')));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    final left = audio.controller.sleepAt!.difference(DateTime.now());
    expect(
      left.inSeconds,
      inInclusiveRange(44 * 60 + 55, 45 * 60),
      reason: 'forty-five minutes, not one more',
    );
    expect(find.text('Stop music after'), findsNothing, reason: 'sheet closed');
    audio.controller.cancelSleepTimer();
    await tester.pumpAndSettle();
  });

  testWidgets('Start stays off until a time is picked, then uses the picked '
      'time', (tester) async {
    final (:audio, players: _, sheet: _) = await open(tester);
    await openSleep(tester);
    final start = find.byKey(const ValueKey('sleep-start'));
    expect(tester.widget<FilledButton>(start).onPressed, isNull);

    // Turn the minutes wheel up by five (each entry is 32 logical pixels).
    final picker = find.byKey(const ValueKey('sleep-picker'));
    await tester.dragFrom(tester.getCenter(picker), const Offset(0, -32 * 5));
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(start).onPressed, isNotNull);
    await tester.tap(start);
    await tester.pump(const Duration(milliseconds: 500));
    final left = audio.controller.sleepAt!.difference(DateTime.now());
    expect(
      left.inSeconds,
      inInclusiveRange(4 * 60 + 55, 5 * 60),
      reason: 'five minutes from the wheel',
    );
    audio.controller.cancelSleepTimer();
    await tester.pumpAndSettle();
  });

  testWidgets('"Stop when the current song ends" and turning the timer off', (
    tester,
  ) async {
    final (:audio, players: _, sheet: _) = await open(tester);
    await openSleep(tester);
    await tester.tap(find.byKey(const ValueKey('sleep-after-track')));
    await tester.pumpAndSettle();
    expect(audio.controller.sleepAfterTrack, isTrue);

    await openSleep(tester);
    expect(find.text('Turn off timer'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('sleep-cancel')));
    await tester.pumpAndSettle();
    expect(audio.controller.sleepTimerActive, isFalse);
  });

  testWidgets('the queue row offers "Stop after this track" and shows the '
      'mark', (tester) async {
    final (:audio, players: _, sheet: _) = await open(tester);
    final other = AudioTrack(
      reference: Uri.file('/music/Evening Song.mp3'),
      details: const FileDetails(name: 'Evening Song.mp3'),
      tags: const AudioTags(title: 'Evening Song', artist: 'The Band'),
    );
    unawaited(audio.controller.playTracks([song, other]));
    await tester.pump(const Duration(milliseconds: 700));
    await tester.tap(find.byTooltip('Queue').last);
    await tester.pump(const Duration(milliseconds: 700));
    expect(find.text('STOPS AFTER'), findsNothing);

    await tester.tap(find.byTooltip('Options for Evening Song'));
    await tester.pump(const Duration(milliseconds: 700));
    expect(find.text('Stop after this track'), findsOneWidget);
    await tester.tapAt(const Offset(5, 5)); // close the menu
    await tester.pumpAndSettle();

    // Choosing it marks the row, and the menu then offers to clear it.
    await tester.tap(find.byTooltip('Options for Evening Song'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Stop after this track'));
    await tester.pumpAndSettle();
    expect(
      audio.controller.stopAfterEntryId,
      audio.controller.queue.entries[1].id,
    );
    expect(find.text('STOPS AFTER'), findsOneWidget);
    await tester.tap(find.byTooltip('Options for Evening Song'));
    await tester.pumpAndSettle();
    expect(find.text('Do not stop after this track'), findsOneWidget);
  });
}
