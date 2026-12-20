import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/features/audio/presentation/now_playing_landscape.dart';
import 'package:porta/features/audio/presentation/now_playing_pull_up_bar.dart';
import 'package:porta/features/audio/presentation/vinyl_record.dart';

const _size = 400.0;

Widget _record({
  required bool playing,
  ValueChanged<double>? onTurn,
  VoidCallback? onTurnStart,
  VoidCallback? onTurnEnd,
  VoidCallback? onTap,
  bool still = false,
}) => MediaQuery(
  data: MediaQueryData(disableAnimations: still),
  child: MaterialApp(
    home: Scaffold(
      body: Center(
        child: VinylRecord(
          key: const ValueKey('record'),
          diameter: _size,
          label: (d) => SizedBox.square(
            dimension: d,
            child: const ColoredBox(color: Color(0xFF336699)),
          ),
          playing: playing,
          disc: const Color(0xFF6B3A30),
          onTurn: onTurn,
          onTurnStart: onTurnStart,
          onTurnEnd: onTurnEnd,
          onTap: onTap,
        ),
      ),
    ),
  ),
);

/// How far the label has turned, in radians.
double _angle(WidgetTester tester) {
  final transform = tester.widget<Transform>(
    find
        .descendant(
          of: find.byKey(const ValueKey('record')),
          matching: find.byType(Transform),
        )
        .first,
  );
  final m = transform.transform.storage;
  return math.atan2(m[1], m[0]);
}

double _arm(WidgetTester tester) {
  final paints = tester.widgetList<CustomPaint>(
    find.descendant(
      of: find.byKey(const ValueKey('record')),
      matching: find.byType(CustomPaint),
    ),
  );
  return paints
      .map((p) => p.painter)
      .whereType<VinylTonearmPainter>()
      .single
      .down;
}

void main() {
  testWidgets(
    'the label turns while a song plays and stops when it is paused',
    (tester) async {
      await tester.pumpWidget(_record(playing: true));
      final first = _angle(tester);
      await tester.pump(const Duration(milliseconds: 900));
      final later = _angle(tester);
      expect(later, isNot(closeTo(first, 0.2)), reason: 'it turned');

      await tester.pumpWidget(_record(playing: false));
      await tester.pump(const Duration(milliseconds: 50));
      final stopped = _angle(tester);
      await tester.pump(const Duration(milliseconds: 900));
      expect(_angle(tester), closeTo(stopped, 1e-6), reason: 'paused: still');
    },
  );

  testWidgets('with animations turned off it never turns', (tester) async {
    await tester.pumpWidget(_record(playing: true, still: true));
    final first = _angle(tester);
    await tester.pump(const Duration(seconds: 2));
    expect(_angle(tester), first);
  });

  testWidgets('the tonearm rests on the record while playing and swings away '
      'when paused', (tester) async {
    await tester.pumpWidget(_record(playing: true));
    await tester.pump(const Duration(seconds: 1));
    expect(_arm(tester), closeTo(1, 0.001));

    await tester.pumpWidget(_record(playing: false));
    await tester.pump(const Duration(milliseconds: 200));
    final midway = _arm(tester);
    expect(midway, inExclusiveRange(0.0, 1.0), reason: 'it swings, not jumps');
    await tester.pump(const Duration(seconds: 1));
    expect(_arm(tester), closeTo(0, 0.001));
  });

  group('turning the record with a finger', () {
    Offset at(Offset centre, double degrees, [double r = 0.7]) {
      final a = degrees * math.pi / 180;
      return centre + Offset(math.cos(a), math.sin(a)) * (_size / 2 * r);
    }

    testWidgets('clockwise is forward, anticlockwise is back, and the label '
        'follows the finger', (tester) async {
      final turns = <double>[];
      var started = 0;
      var ended = 0;
      await tester.pumpWidget(
        _record(
          playing: false,
          onTurn: turns.add,
          onTurnStart: () => started++,
          onTurnEnd: () => ended++,
        ),
      );
      final centre = tester.getCenter(find.byKey(const ValueKey('record')));
      final before = _angle(tester);

      // A quarter turn clockwise (on screen, angles grow clockwise).
      var gesture = await tester.startGesture(at(centre, 0));
      await gesture.moveTo(at(centre, 45));
      await gesture.moveTo(at(centre, 90));
      await tester.pump();
      expect(started, 1);
      expect(turns.last, closeTo(0.25, 0.01));
      expect(_angle(tester) - before, closeTo(math.pi / 2, 0.05));
      await gesture.up();
      await tester.pump();
      expect(ended, 1);

      // Three quarters of a turn the other way, across the half-turn mark.
      turns.clear();
      gesture = await tester.startGesture(at(centre, 0));
      for (final degrees in [-60, -120, -180, -240, -270]) {
        await gesture.moveTo(at(centre, degrees.toDouble()));
      }
      await tester.pump();
      expect(turns.last, closeTo(-0.75, 0.01));
      await gesture.up();
    });

    testWidgets('the label rests while the finger is on it, then spins on', (
      tester,
    ) async {
      await tester.pumpWidget(_record(playing: true, onTurn: (_) {}));
      final centre = tester.getCenter(find.byKey(const ValueKey('record')));
      final gesture = await tester.startGesture(at(centre, 0));
      await gesture.moveTo(at(centre, 30));
      await tester.pump();
      final held = _angle(tester);
      await tester.pump(const Duration(milliseconds: 900));
      expect(_angle(tester), closeTo(held, 1e-6), reason: 'it stays under it');
      await gesture.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 900));
      expect(_angle(tester), isNot(closeTo(held, 0.2)), reason: 'spins again');
    });

    testWidgets('without a handler the record cannot be turned', (
      tester,
    ) async {
      await tester.pumpWidget(_record(playing: false));
      final centre = tester.getCenter(find.byKey(const ValueKey('record')));
      final before = _angle(tester);
      final gesture = await tester.startGesture(at(centre, 0));
      await gesture.moveTo(at(centre, 90));
      await gesture.up();
      await tester.pump();
      expect(_angle(tester), before);
    });
  });

  testWidgets('tapping the record calls back', (tester) async {
    var taps = 0;
    await tester.pumpWidget(_record(playing: false, onTap: () => taps++));
    await tester.tapAt(tester.getCenter(find.byKey(const ValueKey('record'))));
    expect(taps, 1);
  });

  // The whole landscape layout around the record ------------------------------

  for (final size in const [Size(1070, 494), Size(892, 412), Size(740, 360)]) {
    testWidgets('the record never reaches into the controls at '
        '${size.width.round()}x${size.height.round()}', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: MaterialApp(
            home: Scaffold(
              body: NowPlayingLandscape(
                label: (d) => SizedBox.square(dimension: d),
                playing: true,
                details: const Text('Title'),
                progress: const Slider(value: 0.4, onChanged: null),
                transport: const Text('transport'),
                lyrics: const Text('lyrics'),
                destination: null,
                onSelect: (_) {},
                onCollapse: () {},
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      final record = tester.getRect(find.byKey(const ValueKey('vinyl-record')));
      final radius = record.width / (1 + 2 * VinylRecord.margin) / 2;
      final discRight = record.center.dx + radius * 1.02 + 4;
      for (final text in ['Title', 'lyrics', 'transport']) {
        expect(
          tester.getRect(find.text(text)).left,
          greaterThan(discRight),
          reason: '$text starts right of the record',
        );
      }
      // The title is above the lyrics, which sit above the transport.
      expect(
        tester.getRect(find.text('Title')).bottom,
        lessThanOrEqualTo(tester.getRect(find.text('lyrics')).top + 1),
      );
      expect(
        tester.getRect(find.text('lyrics')).bottom,
        lessThanOrEqualTo(tester.getRect(find.text('transport')).top),
      );
      // The record is cropped on the left, as a turntable seen close up.
      expect(record.left, lessThan(0));
    });
  }

  testWidgets('the record and the pane fill the window under the bars, and '
      'the controls keep clear of them', (tester) async {
    tester.view.physicalSize = const Size(1070, 494);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    const insets = EdgeInsets.only(left: 30, top: 24, bottom: 20);
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: MaterialApp(
          home: Scaffold(
            body: NowPlayingLandscape(
              insets: insets,
              label: (d) => SizedBox.square(dimension: d),
              details: const Text('Title'),
              progress: const SizedBox(),
              transport: const Text('transport'),
              lyrics: const Text('lyrics'),
              destination: NowPlayingSheetKind.queue,
              onSelect: (_) {},
              onCollapse: () {},
              pane: const Text('the queue'),
            ),
          ),
        ),
      ),
    );
    final window = tester.getRect(find.byType(NowPlayingLandscape));
    final record = tester.getRect(find.byKey(const ValueKey('vinyl-record')));
    // The record reaches under the status bar and past the bottom bar.
    expect(record.top, lessThan(insets.top));
    expect(record.bottom, greaterThan(window.bottom - insets.bottom));
    // The sheet reaches the bottom edge and the right edge; the title row
    // stays above it and clear of the status bar.
    final pane = tester.getRect(find.byKey(const ValueKey('landscape-pane')));
    expect(pane.bottom, window.bottom);
    expect(pane.right, window.right);
    expect(tester.getRect(find.text('Title')).top, greaterThan(insets.top));
    expect(tester.getRect(find.text('Title')).bottom, lessThan(pane.top));
    // The sheet's own content keeps clear of the bottom bar.
    expect(
      tester.getRect(find.text('the queue')).bottom,
      lessThanOrEqualTo(window.bottom - insets.bottom),
    );
    expect(find.text('the queue'), findsOneWidget);
    expect(find.byKey(const ValueKey('vinyl-record')), findsOneWidget);
  });

  testWidgets('the Equalizer, Lyrics and Queue buttons are round icons, '
      'without words', (tester) async {
    tester.view.physicalSize = const Size(1070, 494);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    NowPlayingSheetKind? chosen;
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: MaterialApp(
          home: Scaffold(
            body: NowPlayingLandscape(
              label: (d) => SizedBox.square(dimension: d),
              details: const Text('Title'),
              progress: const SizedBox(),
              transport: const SizedBox(),
              destination: null,
              onSelect: (kind) => chosen = kind,
              onCollapse: () {},
            ),
          ),
        ),
      ),
    );
    for (final name in ['Equalizer', 'Lyrics', 'Queue']) {
      final button = find.byKey(ValueKey('landscape-$name'));
      expect(button, findsOneWidget);
      expect(tester.getSize(button).width, lessThanOrEqualTo(48));
      expect(find.text(name), findsNothing);
    }
    await tester.tap(find.byKey(const ValueKey('landscape-Queue')));
    expect(chosen, NowPlayingSheetKind.queue);
  });
}
