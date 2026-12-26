import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/features/online/network_gateway.dart';
import 'package:porta/features/online/online_feature.dart';
import 'package:porta/features/online/online_services.dart';
import 'package:porta/features/video/data/video_store.dart';
import 'package:porta/features/video/domain/found_details.dart';
import 'package:porta/features/video/domain/shows.dart';
import 'package:porta/features/video/presentation/find_details.dart';

import 'support/fake_online.dart';

const _key = 'test-token-not-a-real-one';
final _jpeg = [0xFF, 0xD8, 0xFF, 0xE0, 0, 0, 0, 0, 0, 0, 0, 0, 0];

Future<OnlineServices> _online(FakeTransport transport) async {
  final online = OnlineServices.inMemory(transport: transport);
  await online.store.setEnabled(true);
  await online.store.setFeature(OnlineFeature.filmDetails, true);
  await online.store.setTmdbKey(_key);
  return online;
}

void main() {
  test('is off until it is switched on by itself', () async {
    final transport = FakeTransport();
    final online = OnlineServices.inMemory(transport: transport);
    await online.store.setEnabled(true);
    await online.store.setTmdbKey(_key);
    expect(online.store.featureOn(OnlineFeature.filmDetails), isFalse);
    await expectLater(
      online.films.search('Dune', series: false),
      throwsA(
        isA<OnlineFailure>().having(
          (f) => f.problem,
          'problem',
          OnlineProblem.disabled,
        ),
      ),
    );
    expect(transport.requests, isEmpty);
  });

  test('sends the title, with the key in a header only', () async {
    final transport = FakeTransport([
      jsonAnswer({
        'results': [
          {
            'id': 7,
            'name': 'Dark',
            'first_air_date': '2017-12-01',
            'overview': 'A town.',
            'poster_path': '/abcDEF123.jpg',
          },
          {'id': 8, 'name': 'Odd', 'poster_path': '/../../etc'},
          {'name': 'no id'},
        ],
      }),
      TransportResponse(200, const {}, _jpeg),
    ]);
    final online = await _online(transport);
    final matches = await online.films.search(' Dark ', series: true);

    final asked = transport.requests.single;
    expect(asked.host, 'api.themoviedb.org');
    expect(asked.path, '/3/search/tv');
    expect(asked.queryParameters, {'query': 'Dark', 'include_adult': 'false'});
    expect('$asked', isNot(contains(_key)));
    expect(transport.sentHeaders.single['authorization'], 'Bearer $_key');

    expect(matches.map((m) => (m.title, m.year, m.posterPath)), [
      ('Dark', 2017, '/abcDEF123.jpg'),
      ('Odd', null, null),
    ]);
    expect(await online.films.poster(matches.first), _jpeg);
    expect(transport.requests.last.host, 'image.tmdb.org');
    expect(transport.sentHeaders.last, isNot(contains('authorization')));
    for (final entry in online.store.activity) {
      expect('${entry.toJson()}', isNot(contains(_key)));
    }
  });

  test('a key that could break a header is refused', () async {
    final online = OnlineServices.inMemory();
    expect(await online.store.setTmdbKey('abc\r\nx-evil: 1234567890'), isFalse);
    expect(online.store.tmdbKey, isNull);
  });

  test('what was found is kept six months at most, with its cover', () async {
    final folder = Directory.systemTemp.createTempSync('porta-found-');
    addTearDown(() => folder.deleteSync(recursive: true));
    final store = VideoStore(posterFolder: () async => folder);
    final at = DateTime.now();
    await store.setFound(
      'a',
      FoundDetails(id: 1, title: 'A', at: at),
      picture: Uint8List.fromList(_jpeg),
    );
    final cover = File(store.found('a')!.poster!);
    expect(cover.existsSync(), isTrue);
    await store.setFound(
      'old',
      FoundDetails(
        id: 2,
        title: 'Old',
        at: at.subtract(const Duration(days: 181)),
      ),
    );
    expect(store.found('old'), isNull);
    await store.removeExpiredFound(at.add(const Duration(days: 179)));
    expect(cover.existsSync(), isTrue);
    await store.removeExpiredFound(at.add(const Duration(days: 180)));
    expect(store.found('a'), isNull);
    expect(cover.existsSync(), isFalse);
  });

  test('the title offered is the name without release tags', () {
    expect(
      searchTitleOf('Dune.Part.Two.2024.1080p.WEB-DL.x265.mkv'),
      'Dune Part Two',
    );
    expect(searchTitleOf('[Grp] Heat (1995).mp4'), 'Heat');
    expect(searchTitleOf('1917.mp4'), '1917');
  });

  testWidgets('one film is looked up only after the viewer asks', (
    tester,
  ) async {
    final transport = FakeTransport();
    final online = OnlineServices.inMemory(transport: transport);
    final store = VideoStore();
    await tester.pumpWidget(
      OnlineScope(
        services: online,
        child: MaterialApp(
          home: Scaffold(
            body: ListenableBuilder(
              listenable: store,
              builder: (context, _) => FindDetailsButtons(
                store: store,
                foundKey: 'film',
                title: 'Heat',
                series: false,
              ),
            ),
          ),
        ),
      ),
    );
    Future<void> open() async {
      await tester.tap(find.text('Find details'));
      await tester.pumpAndSettle();
    }

    await open();
    expect(find.textContaining('Nothing is sent until you do'), findsOneWidget);
    expect(find.text('Search'), findsNothing);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    await online.store.setEnabled(true);
    await online.store.setFeature(OnlineFeature.filmDetails, true);
    await online.store.setTmdbKey(_key);
    await open();
    expect(transport.requests, isEmpty, reason: 'not until Search');
    transport.add(
      jsonAnswer({
        'results': [
          {'id': 949, 'title': 'Heat', 'release_date': '1995-12-15'},
        ],
      }),
    );
    await tester.enterText(find.byType(TextField), 'Heat 2');
    await tester.tap(find.text('Search'));
    await tester.pumpAndSettle();
    expect(transport.requests.single.queryParameters['query'], 'Heat 2');
    await tester.tap(find.text('Heat (1995)'));
    await tester.pumpAndSettle();
    expect(store.found('film')?.year, 1995);
    expect(find.byType(AlertDialog), findsNothing);

    await tester.tap(find.text('Remove downloaded details'));
    await tester.pumpAndSettle();
    expect(store.found('film'), isNull);
  });
}
