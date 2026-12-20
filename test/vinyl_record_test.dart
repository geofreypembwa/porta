import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/features/audio/presentation/now_playing_landscape.dart';
import 'package:porta/features/audio/presentation/now_playing_pull_up_bar.dart';
import 'package:porta/features/audio/presentation/vinyl_record.dart';

const _size = 400.0;

Widget _record({
  required bool playing,
  double progress = 0.25,
  ValueChanged<double>? onSeek,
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
          progress: progress,
          disc: const Color(0xFF6B3A30),
          accent: const Color(0xFFFFFFFF),
          onSeek: onSeek,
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

  testWidgets('dragging along the arc on the rim seeks; elsewhere does not', (
    tester,
  ) async {
    final chosen = <double>[];
    await tester.pumpWidget(_record(playing: true, onSeek: chosen.add));
    final centre = tester.getCenter(find.byKey(const ValueKey('record')));
    Offset onArc(double degrees) {
      final r = _size / 2 * 1.07;
      final a = degrees * math.pi / 180;
      return centre + Offset(math.cos(a), math.sin(a)) * r;
    }

    // From the top of the arc to its middle.
    final gesture = await tester.startGesture(onArc(vinylArcStart));
    await gesture.moveTo(onArc(0));
    await gesture.up();
    await tester.pump();
    expect(chosen, hasLength(1));
    expect(chosen.single, closeTo(0.5, 0.03));

    // A drag that starts on the label is not a seek.
    chosen.clear();
    final inside = await tester.startGesture(centre);
    await inside.moveTo(centre + const Offset(60, 20));
    await inside.up();
    await tester.pump();
    expect(chosen, isEmpty);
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
                fraction: 0.4,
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
      final discRight = record.center.dx + radius * 1.07 + 4;
      for (final text in ['Title', 'lyrics', 'transport']) {
        expect(
          tester.getRect(find.text(text)).left,
          greaterThan(discRight),
          reason: '$text starts right of the record and its arc',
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

  testWidgets('an open pane replaces the lyrics but keeps the transport', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1070, 494);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: MaterialApp(
          home: Scaffold(
            body: NowPlayingLandscape(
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
    expect(find.text('the queue'), findsOneWidget);
    expect(find.text('transport'), findsOneWidget);
    expect(find.text('lyrics'), findsNothing);
    expect(find.byKey(const ValueKey('vinyl-record')), findsOneWidget);
  });
}
