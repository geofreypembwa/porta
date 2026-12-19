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

void main() {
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
      expect(mini['artwork']!.width, 48);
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
