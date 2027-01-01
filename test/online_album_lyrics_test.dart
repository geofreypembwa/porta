import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/app/porta_theme.dart';
import 'package:porta/features/audio/audio_services.dart';
import 'package:porta/features/audio/data/audio_store.dart';
import 'package:porta/features/audio/domain/audio_track.dart';
import 'package:porta/features/audio/playback/audio_controller.dart';
import 'package:porta/features/audio/presentation/album_lyrics_screen.dart';
import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/online/network_gateway.dart';
import 'package:porta/features/online/online_feature.dart';
import 'package:porta/features/online/online_services.dart';

import 'support/fake_audio.dart';
import 'support/fake_online.dart';
import 'support/test_file_access.dart';

AudioTrack song(String title, {String? artist = 'Ada'}) => AudioTrack(
  reference: Uri.parse('content://songs/$title'),
  details: FileDetails(name: '$title secret.mp3'),
  folder: 'Music',
  duration: const Duration(seconds: 200),
  tags: AudioTags(title: title, artist: artist),
);

Map<String, Object?> record(String title, {String? name}) => {
  'trackName': name ?? title,
  'artistName': 'Ada',
  'duration': 200,
  'instrumental': false,
  'syncedLyrics': '[00:01.00]Words of $title',
};

void main() {
  late AudioServices audio;
  late FakeTransport transport;
  late OnlineServices online;

  setUp(() async {
    final store = AudioStore();
    audio = AudioServices(
      store: store,
      controller: AudioController(
        store: store,
        open: (t) async => SelectedFile(
          details: t.details,
          access: TestFileAccess(Uint8List(0)),
          reference: t.reference,
        ),
        createPlayer: FakePlayer.new,
      ),
    );
    transport = FakeTransport();
    online = OnlineServices.inMemory(transport: transport);
    await online.store.setEnabled(true);
    await online.store.setFeature(OnlineFeature.lyrics, true);
  });
  tearDown(() => online.dispose());

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
  }

  Future<void> open(WidgetTester tester, List<AudioTrack> tracks) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      OnlineScope(
        services: online,
        child: AudioScope(
          services: audio,
          child: MaterialApp(
            theme: portaTheme(Brightness.light),
            home: BatchLyricsScreen(title: 'Album', tracks: tracks),
          ),
        ),
      ),
    );
    await settle(tester);
  }

  testWidgets('shows what will be looked up and sends nothing before', (
    tester,
  ) async {
    final had = song('Had');
    await audio.store.setAddedLyrics(had.reference, 'old words');
    await open(tester, [
      had,
      song('One'),
      song('Nameless', artist: null),
      song('Two'),
    ]);
    expect(find.text('1 song with lyrics already: skipped.'), findsOneWidget);
    expect(find.textContaining('1 song without a title'), findsOneWidget);
    expect(find.text('Look up 2 songs'), findsOneWidget);
    expect(find.widgetWithText(ListTile, 'One'), findsOneWidget);
    expect(find.widgetWithText(ListTile, 'Had'), findsNothing);
    expect(transport.requests, isEmpty);
  });

  testWidgets('saves the sure ones and leaves the rest to review', (
    tester,
  ) async {
    final tracks = [song('One'), song('Unsure'), song('Gone')];
    transport
      ..add(jsonAnswer(record('One')))
      // Unsure: no exact match, and the title only nearly fits.
      ..add(jsonAnswer({}, status: 404))
      ..add(jsonAnswer([record('Unsure', name: 'Unsure (Live)')]))
      ..add(jsonAnswer({}, status: 404))
      ..add(jsonAnswer([]));
    await open(tester, tracks);
    await tester.tap(find.text('Look up 3 songs'));
    await settle(tester);

    expect(find.text('Added lyrics to 1 song.'), findsOneWidget);
    expect(audio.store.hasAddedLyrics(tracks[0].reference), isTrue);
    expect(audio.store.hasAddedLyrics(tracks[1].reference), isFalse);
    expect(audio.store.hasAddedLyrics(tracks[2].reference), isFalse);
    expect(find.text('Check these'), findsOneWidget);
    expect(find.text('Not found'), findsOneWidget);
    expect(
      transport.requests.join(' ').toLowerCase(),
      isNot(contains('secret')),
    );

    // Reviewing one goes through the search, and picking saves it.
    transport.add(jsonAnswer([record('Unsure', name: 'Unsure (Live)')]));
    await tester.tap(find.text('Review'));
    await settle(tester);
    await tester.tap(find.widgetWithText(ListTile, 'Unsure (Live)'));
    await settle(tester);
    await tester.tap(find.text('Use these lyrics'));
    await settle(tester);
    expect(audio.store.hasAddedLyrics(tracks[1].reference), isTrue);
    expect(find.text('Added lyrics to 2 songs.'), findsOneWidget);
    expect(find.text('Check these'), findsNothing);
  });

  testWidgets('one at a time, and Stop keeps nothing that came late', (
    tester,
  ) async {
    final tracks = [song('One'), song('Two'), song('Three')];
    final slow = Completer<TransportResponse>();
    transport
      ..add(jsonAnswer(record('One')))
      ..add(slow.future);
    await open(tester, tracks);
    await tester.tap(find.text('Look up 3 songs'));
    await settle(tester);
    expect(find.text('Looked up 1 of 3.'), findsOneWidget);
    expect(transport.requests, hasLength(2));

    await tester.tap(find.text('Stop'));
    await tester.pump();
    slow.complete(jsonAnswer(record('Two')));
    await settle(tester);
    expect(transport.requests, hasLength(2));
    expect(audio.store.hasAddedLyrics(tracks[0].reference), isTrue);
    expect(audio.store.hasAddedLyrics(tracks[1].reference), isFalse);
    expect(find.text('2 songs not looked up.'), findsOneWidget);
  });

  testWidgets('leaving the screen stops the run', (tester) async {
    final slow = Completer<TransportResponse>();
    transport.add(slow.future);
    await open(tester, [song('One'), song('Two')]);
    await tester.tap(find.text('Look up 2 songs'));
    await settle(tester);
    await tester.pumpWidget(const SizedBox());
    slow.complete(jsonAnswer(record('One')));
    await settle(tester);
    expect(transport.requests, hasLength(1));
    expect(audio.store.hasAddedLyrics(song('One').reference), isFalse);
  });

  testWidgets('a dead connection ends the run and says why', (tester) async {
    transport.add(const OnlineFailure(OnlineProblem.offline));
    await open(tester, [song('One'), song('Two')]);
    await tester.tap(find.text('Look up 2 songs'));
    await settle(tester);
    expect(transport.requests, hasLength(1));
    expect(find.textContaining('Couldn’t connect'), findsOneWidget);
    expect(find.text('2 songs not looked up.'), findsOneWidget);
  });

  testWidgets('asks first when lyrics lookup is off', (tester) async {
    await online.store.setFeature(OnlineFeature.lyrics, false);
    await open(tester, [song('One')]);
    await tester.tap(find.text('Look up 1 song'));
    await settle(tester);
    expect(find.byKey(const Key('lyrics-online-consent')), findsOneWidget);
    await tester.tap(find.text('Not now'));
    await settle(tester);
    expect(transport.requests, isEmpty);
    expect(find.text('Look up 1 song'), findsOneWidget);
  });
}
