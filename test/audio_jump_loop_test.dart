import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'audio_eq_sheet_test.dart' show open;

Future<void> openMore(WidgetTester tester) async {
  await tester.tap(find.byTooltip('More options').first);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Jump to time seeks to the chosen time', (tester) async {
    final (:audio, :players, sheet: _) = await open(tester);
    players.single.advance(const Duration(seconds: 10));
    await tester.pump();
    await openMore(tester);
    await tester.tap(find.text('Jump to time'));
    await tester.pumpAndSettle();
    expect(find.text('This track is 3:00 long.'), findsOneWidget);

    // Two minutes on the minute wheel, on top of the current ten seconds.
    await tester.dragFrom(
      tester.getCenter(find.byKey(const ValueKey('jump-picker'))),
      const Offset(0, -32 * 2),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('jump-go')));
    await tester.pumpAndSettle();
    expect(players.single.seeks.last, const Duration(minutes: 2, seconds: 10));
  });

  testWidgets('a time past the end jumps to the end', (tester) async {
    final (:audio, :players, sheet: _) = await open(tester);
    await openMore(tester);
    await tester.tap(find.text('Jump to time'));
    await tester.pumpAndSettle();
    // Nine minutes is past a three-minute track.
    await tester.dragFrom(
      tester.getCenter(find.byKey(const ValueKey('jump-picker'))),
      const Offset(0, -32 * 9),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('jump-go')));
    await tester.pumpAndSettle();
    expect(players.single.seeks.last, const Duration(minutes: 3));
  });

  testWidgets('A-B repeat: set A, set B, the indicator shows, clear', (
    tester,
  ) async {
    final (:audio, :players, sheet: _) = await open(tester);
    final player = players.single;
    player.advance(const Duration(seconds: 20));
    await tester.pump();
    await openMore(tester);
    await tester.tap(find.text('A–B repeat'));
    await tester.pumpAndSettle();
    // B is off until A is set.
    expect(
      tester.widget<ListTile>(find.byKey(const ValueKey('loop-b'))).enabled,
      isFalse,
    );
    await tester.tap(find.byKey(const ValueKey('loop-a')));
    await tester.pumpAndSettle();
    expect(audio.controller.loopA, const Duration(seconds: 20));
    expect(find.byKey(const ValueKey('loop-indicator')), findsOneWidget);

    // Setting B at the same place is refused with a message.
    await openMore(tester);
    await tester.tap(find.text('A–B repeat (set the end)'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('loop-b')));
    await tester.pump();
    expect(find.text('The end must be after the start.'), findsOneWidget);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(audio.controller.loopB, isNull);

    player.advance(const Duration(seconds: 25));
    await tester.pump();
    await openMore(tester);
    await tester.tap(find.text('A–B repeat (set the end)'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('loop-b')));
    await tester.pumpAndSettle();
    expect(audio.controller.looping, isTrue);
    expect(player.properties['ab-loop-a'], '20.000');
    expect(player.properties['ab-loop-b'], '45.000');
    expect(find.text('0:20–0:45'), findsOneWidget);

    await openMore(tester);
    await tester.tap(find.text('A–B repeat (on)'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('loop-clear')));
    await tester.pumpAndSettle();
    expect(audio.controller.loopA, isNull);
    expect(find.byKey(const ValueKey('loop-indicator')), findsNothing);
  });
}
