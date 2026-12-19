import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:porta/features/audio/presentation/player_composition.dart';

Widget _layout(double progress) => MaterialApp(
  home: Scaffold(
    body: Center(
      child: SizedBox(
        width: 412,
        height: 915,
        child: PlayerCompositionLayout(
          progress: progress,
          artwork: const ColoredBox(
            key: ValueKey('artwork-child'),
            color: Colors.red,
          ),
          metadata: const Column(
            key: ValueKey('metadata-child'),
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Title', key: ValueKey('title-child')),
              Text('Artist', key: ValueKey('artist-child')),
            ],
          ),
          progressBlock: const ColoredBox(
            key: ValueKey('progress-child'),
            color: Colors.blue,
          ),
          transport: const ColoredBox(
            key: ValueKey('transport-child'),
            color: Colors.green,
          ),
          destination: const ColoredBox(
            key: ValueKey('destination-child'),
            color: Colors.orange,
          ),
        ),
      ),
    ),
  ),
);

Widget _routeLayout(double routeProgress) => MaterialApp(
  home: Scaffold(
    body: Center(
      child: SizedBox(
        width: 412,
        height: 915,
        child: PlayerCompositionLayout(
          progress: 0,
          routeProgress: routeProgress,
          sourceRect: const Rect.fromLTWH(0, 839, 412, 76),
          artwork: const ColoredBox(
            key: ValueKey('route-artwork-child'),
            color: Colors.red,
          ),
          metadata: const Column(
            key: ValueKey('route-metadata-child'),
            children: [
              Text('Title', key: ValueKey('route-title-child')),
              Text('Artist', key: ValueKey('route-artist-child')),
            ],
          ),
          progressBlock: const ColoredBox(
            key: ValueKey('route-progress-child'),
            color: Colors.blue,
          ),
          transport: const ColoredBox(
            key: ValueKey('route-transport-child'),
            color: Colors.green,
          ),
          destination: const ColoredBox(
            key: ValueKey('route-destination-child'),
            color: Colors.orange,
          ),
        ),
      ),
    ),
  ),
);

Rect _rect(WidgetTester tester, String key) =>
    tester.getRect(find.byKey(ValueKey(key)));

const _sizes = [
  Size(412, 915),
  Size(360, 740),
  Size(390, 844),
  Size(600, 960),
  Size(800, 1200),
];

/// The part of two rectangles that is covered by both, in logical pixels.
double _overlap(Rect a, Rect b) {
  final i = a.intersect(b);
  return i.width <= 0.5 || i.height <= 0.5 ? 0 : i.width * i.height;
}

void main() {
  test('the resting layouts are exact: full-width bars at both ends', () {
    for (final size in _sizes) {
      final expanded = PlayerCompositionGeometry.resolve(size, 0);
      expect(expanded.progress.left, 24);
      expect(expanded.progress.right, size.width - 24);
      expect(expanded.metadata.right, size.width - 24);
      expect(expanded.transport.left, 24);
      expect(expanded.destination.height, 0);

      final compact = PlayerCompositionGeometry.resolve(size, 1);
      expect(compact.progress.left, 12);
      expect(compact.progress.right, size.width - 12);
      expect(compact.artwork, const Rect.fromLTWH(12, 12, 44, 44));
      expect(compact.metadata.top, 13);
      expect(compact.transport.top, 10);
      expect(compact.transport.right, size.width - 4);
      expect(compact.destination.top, 112);

      // Arriving at the expanded layout by the Mini-Player route lands on the
      // same rectangles as resting there.
      final arrived = PlayerCompositionGeometry.resolve(
        size,
        0,
        routeProgress: 1,
        sourceRect: Rect.fromLTWH(0, size.height - 76, size.width, 76),
      );
      expect(arrived.progress, expanded.progress);
      expect(arrived.metadata, expanded.metadata);
      expect(arrived.transport, expanded.transport);
      expect(arrived.artwork, expanded.artwork);
    }
  });

  test('the compact header is the Mini-Player row, so the route ends match it', () {
    // The Mini-Player's real measurements: a 44 dp cover 12 dp in and 12 below
    // the card's top (2 dp line + 10), the text at 68, previous/play/next
    // against the right edge. At route progress 0 the player must sit exactly
    // there, and the compact header must be the same row.
    for (final size in _sizes) {
      const top = 500.0;
      final source = Rect.fromLTWH(0, top, size.width, 76);
      final atMini = PlayerCompositionGeometry.resolve(
        size,
        0,
        routeProgress: 0,
        sourceRect: source,
      );
      final compact = PlayerCompositionGeometry.resolve(size, 1);
      expect(atMini.artwork, compact.artwork.shift(const Offset(0, top)));
      expect(atMini.metadata, compact.metadata.shift(const Offset(0, top)));
      expect(atMini.transport, compact.transport.shift(const Offset(0, top)));
      expect(atMini.progress, Rect.fromLTWH(0, top, size.width, 2));
      expect(atMini.artwork.size, const Size(44, 44));
      expect(atMini.transport.width, 148);
    }
  });

  test('no two player elements overlap at any drag progress', () {
    for (final size in _sizes) {
      for (var step = 0; step <= 200; step++) {
        final t = step / 200;
        final g = PlayerCompositionGeometry.resolve(size, t);
        final parts = {
          'artwork': g.artwork,
          'metadata': g.metadata,
          'progress': g.progress,
          'transport': g.transport,
          'destination': g.destination,
        };
        final names = parts.keys.toList();
        for (var i = 0; i < names.length; i++) {
          for (var j = i + 1; j < names.length; j++) {
            expect(
              _overlap(parts[names[i]]!, parts[names[j]]!),
              0,
              reason:
                  '${names[i]} overlaps ${names[j]} at progress $t on $size: '
                  '${parts[names[i]]} vs ${parts[names[j]]}',
            );
          }
        }
      }
    }
  });

  test('the Mini-Player hand-off keeps artwork, text and controls apart', () {
    for (final size in _sizes) {
      final source = Rect.fromLTWH(0, size.height - 76, size.width, 76);
      for (var step = 0; step <= 200; step++) {
        final t = step / 200;
        final g = PlayerCompositionGeometry.resolve(
          size,
          0,
          routeProgress: t,
          sourceRect: source,
        );
        final parts = {
          'artwork': g.artwork,
          'metadata': g.metadata,
          'transport': g.transport,
        };
        final names = parts.keys.toList();
        for (var i = 0; i < names.length; i++) {
          for (var j = i + 1; j < names.length; j++) {
            expect(
              _overlap(parts[names[i]]!, parts[names[j]]!),
              0,
              reason:
                  '${names[i]} overlaps ${names[j]} at route $t on $size: '
                  '${parts[names[i]]} vs ${parts[names[j]]}',
            );
          }
        }
      }
    }
  });

  test('the elements stay inside the available width', () {
    for (final size in _sizes) {
      for (var step = 0; step <= 100; step++) {
        final g = PlayerCompositionGeometry.resolve(size, step / 100);
        for (final rect in [g.artwork, g.metadata, g.progress, g.transport]) {
          expect(rect.left, greaterThanOrEqualTo(-0.01));
          expect(rect.right, lessThanOrEqualTo(size.width + 0.01));
        }
      }
    }
  });

  testWidgets(
    'shared player geometry changes every rendered element at 0, 25, 50, 75 and 100%',
    (tester) async {
      final snapshots = <double, Map<String, Rect>>{};
      for (final progress in [0.0, 0.25, 0.5, 0.75, 1.0]) {
        await tester.pumpWidget(_layout(progress));
        await tester.pump();
        snapshots[progress] = {
          'artwork': _rect(tester, 'player-composition-artwork'),
          'metadata': _rect(tester, 'player-composition-metadata'),
          'title': _rect(tester, 'title-child'),
          'artist': _rect(tester, 'artist-child'),
          'progress': _rect(tester, 'player-composition-progress'),
          'transport': _rect(tester, 'player-composition-transport'),
          'destination': _rect(tester, 'player-composition-destination'),
        };
      }

      final expanded = snapshots[0.0]!;
      final compact = snapshots[1.0]!;
      expect(compact['artwork']!.width, lessThan(expanded['artwork']!.width));
      expect(compact['artwork']!.top, lessThan(expanded['artwork']!.top));
      expect(compact['metadata']!.top, lessThan(expanded['metadata']!.top));
      expect(compact['title']!.top, lessThan(expanded['title']!.top));
      expect(compact['artist']!.top, lessThan(expanded['artist']!.top));
      expect(
        compact['progress']!.width,
        greaterThan(expanded['progress']!.width),
      );
      expect(compact['transport']!.top, lessThan(expanded['transport']!.top));
      expect(
        compact['destination']!.top,
        lessThan(expanded['destination']!.top),
      );
      expect(compact['destination']!.height, greaterThan(0));

      for (final key in [
        'artwork',
        'metadata',
        'title',
        'artist',
        'progress',
        'transport',
        'destination',
      ]) {
        final values = [
          for (final progress in [0.0, 0.25, 0.5, 0.75, 1.0])
            snapshots[progress]![key]!,
        ];
        for (var i = 1; i < values.length; i++) {
          expect(
            values[i],
            isNot(values[i - 1]),
            reason: '$key must change at each measured progress',
          );
        }
      }
    },
  );

  testWidgets(
    'route geometry interpolates the Mini-Player endpoint into expanded Now Playing',
    (tester) async {
      final snapshots = <double, Map<String, Rect>>{};
      for (final routeProgress in [0.0, 0.25, 0.5, 0.75, 1.0]) {
        await tester.pumpWidget(_routeLayout(routeProgress));
        await tester.pump();
        snapshots[routeProgress] = {
          'artwork': _rect(tester, 'player-composition-artwork'),
          'metadata': _rect(tester, 'player-composition-metadata'),
          'title': _rect(tester, 'route-title-child'),
          'artist': _rect(tester, 'route-artist-child'),
          'progress': _rect(tester, 'player-composition-progress'),
          'transport': _rect(tester, 'player-composition-transport'),
        };
      }

      final mini = snapshots[0.0]!;
      final expanded = snapshots[1.0]!;
      expect(mini['artwork']!.width, 44);
      expect(expanded['artwork']!.width, greaterThan(mini['artwork']!.width));
      expect(expanded['metadata']!.top, lessThan(mini['metadata']!.top));
      expect(expanded['title']!.top, lessThan(mini['title']!.top));
      expect(expanded['artist']!.top, lessThan(mini['artist']!.top));
      expect(expanded['progress']!.width, lessThan(mini['progress']!.width));
      expect(expanded['transport']!.top, lessThan(mini['transport']!.top));

      for (final key in [
        'artwork',
        'metadata',
        'title',
        'artist',
        'progress',
        'transport',
      ]) {
        final values = [
          for (final routeProgress in [0.0, 0.25, 0.5, 0.75, 1.0])
            snapshots[routeProgress]![key]!,
        ];
        for (var i = 1; i < values.length; i++) {
          expect(
            values[i],
            isNot(values[i - 1]),
            reason: '$key must change through the route geometry',
          );
        }
      }
    },
  );
}
