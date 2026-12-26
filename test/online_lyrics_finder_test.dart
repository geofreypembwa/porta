import 'package:flutter_test/flutter_test.dart';
import 'package:porta/features/online/lyrics_finder.dart';
import 'package:porta/features/online/network_gateway.dart';
import 'package:porta/features/online/online_feature.dart';
import 'package:porta/features/online/online_store.dart';

import 'support/fake_online.dart';

Map<String, Object?> record({
  String artist = 'Ada',
  double duration = 200,
  String? synced = '[00:01.00]Hello',
  String? plain = 'Hello',
  bool instrumental = false,
}) => {
  'trackName': 'Song',
  'artistName': artist,
  'albumName': 'Album',
  'duration': duration,
  'instrumental': instrumental,
  'syncedLyrics': synced,
  'plainLyrics': plain,
};

void main() {
  late OnlineStore store;
  late FakeTransport transport;
  late LyricsFinder finder;

  setUp(() async {
    store = OnlineStore();
    await store.setEnabled(true);
    await store.setFeature(OnlineFeature.lyrics, true);
    transport = FakeTransport();
    finder = LyricsFinder(
      gateway: NetworkGateway(store: store, transport: transport),
    );
  });

  Future<FoundLyrics?> find({
    String title = 'Song',
    String artist = 'Ada',
    String? album = 'Album',
    Duration? length = const Duration(seconds: 200),
  }) => finder.find(title: title, artist: artist, album: album, length: length);

  test(
    'asks for the title, artist, album and length, and nothing else',
    () async {
      transport.add(jsonAnswer(record()));
      final found = await find();
      expect(found!.synced, isTrue);
      expect(found.text, '[00:01.00]Hello');
      final uri = transport.requests.single;
      expect(uri.scheme, 'https');
      expect(uri.host, 'lrclib.net');
      expect(uri.path, '/api/get');
      expect(uri.queryParameters, {
        'track_name': 'Song',
        'artist_name': 'Ada',
        'album_name': 'Album',
        'duration': '200',
      });
      expect(transport.sentHeaders.single['user-agent'], startsWith('PORTA/'));
      expect(transport.sentHeaders.single.keys, isNot(contains('cookie')));
    },
  );

  test('leaves out an album or length it does not know', () async {
    transport.add(jsonAnswer(record()));
    await find(album: ' ', length: null);
    expect(transport.requests.single.queryParameters.keys, [
      'track_name',
      'artist_name',
    ]);
  });

  test('falls back to plain text when there is no synced version', () async {
    transport.add(jsonAnswer(record(synced: null)));
    final found = await find();
    expect(found!.synced, isFalse);
    expect(found.text, 'Hello');
  });

  test('an instrumental gives nothing and does not search again', () async {
    transport.add(jsonAnswer(record(instrumental: true)));
    expect(await find(), isNull);
    expect(transport.requests, hasLength(1));
  });

  test('without a title and artist nothing is sent at all', () async {
    expect(await find(title: ' '), isNull);
    expect(await find(artist: ''), isNull);
    expect(transport.requests, isEmpty);
    expect(LyricsFinder.canLookUp(null, 'Ada'), isFalse);
    expect(LyricsFinder.canLookUp('Song', null), isFalse);
  });

  group('when there is no exact match', () {
    test(
      'searches and takes the right artist at about the right length',
      () async {
        transport
          ..add(jsonAnswer({'message': 'nope'}, status: 404))
          ..add(
            jsonAnswer([
              record(artist: 'Someone Else'),
              record(duration: 300),
              record(instrumental: true),
              record(duration: 201, synced: null, plain: 'plain one'),
              record(duration: 202, synced: '[00:02.00]Synced two'),
            ]),
          );
        final found = await find();
        expect(found!.text, '[00:02.00]Synced two');
        expect(transport.requests.last.path, '/api/search');
        expect(transport.requests.last.queryParameters, {
          'track_name': 'Song',
          'artist_name': 'Ada',
        });
      },
    );

    test('takes plain text when no result is synced', () async {
      transport
        ..add(jsonAnswer({}, status: 404))
        ..add(jsonAnswer([record(synced: null)]));
      final found = await find();
      expect(found!.synced, isFalse);
    });

    test('gives nothing when every result is the wrong song', () async {
      transport
        ..add(jsonAnswer({}, status: 404))
        ..add(jsonAnswer([record(artist: 'Other'), record(duration: 120)]));
      expect(await find(), isNull);
    });

    test('gives nothing when the search finds nothing', () async {
      transport
        ..add(jsonAnswer({}, status: 404))
        ..add(jsonAnswer([]));
      expect(await find(), isNull);
    });
  });

  test('a result 4 seconds off is the wrong song, 3 seconds is fine', () async {
    transport.add(jsonAnswer(record(duration: 204)));
    transport.add(jsonAnswer([]));
    expect(await find(), isNull);
    transport.add(jsonAnswer(record(duration: 203)));
    expect(await find(), isNotNull);
  });

  test('without a known length the first fitting result is used', () async {
    transport.add(jsonAnswer(record(duration: 999)));
    expect(await find(length: null), isNotNull);
  });

  test('lyrics that are too long are ignored', () async {
    final huge = 'a' * (LyricsFinder.maxChars + 1);
    transport
      ..add(jsonAnswer(record(synced: null, plain: huge)))
      ..add(jsonAnswer([]));
    expect(await find(), isNull);
  });

  test('an answer that is not JSON is bad data', () async {
    transport.add(TransportResponse(200, const {}, 'not json'.codeUnits));
    await expectLater(
      find(),
      throwsA(
        isA<OnlineFailure>().having(
          (e) => e.problem,
          'problem',
          OnlineProblem.badData,
        ),
      ),
    );
  });

  test('network problems reach the caller', () async {
    transport.add(const OnlineFailure(OnlineProblem.offline));
    await expectLater(
      find(),
      throwsA(
        isA<OnlineFailure>().having(
          (e) => e.problem,
          'problem',
          OnlineProblem.offline,
        ),
      ),
    );
    transport.add(jsonAnswer({}, status: 500));
    await expectLater(find(), throwsA(isA<OnlineFailure>()));
  });

  test('does nothing while the switch is off', () async {
    await store.setFeature(OnlineFeature.lyrics, false);
    await expectLater(
      find(),
      throwsA(
        isA<OnlineFailure>().having(
          (e) => e.problem,
          'problem',
          OnlineProblem.disabled,
        ),
      ),
    );
    expect(transport.requests, isEmpty);
    await store.setFeature(OnlineFeature.lyrics, true);
    await store.setEnabled(false);
    await expectLater(find(), throwsA(isA<OnlineFailure>()));
    expect(transport.requests, isEmpty);
  });

  test('the activity list says what was sent, never a name', () async {
    transport.add(jsonAnswer(record()));
    await find();
    final entry = store.activity.single;
    expect(entry.feature, OnlineFeature.lyrics);
    expect(entry.host, 'lrclib.net');
    expect(entry.sent, LyricsFinder.sends);
  });
}
