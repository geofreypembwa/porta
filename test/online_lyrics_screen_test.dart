import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/app/porta_theme.dart';
import 'package:porta/features/audio/audio_services.dart';
import 'package:porta/features/audio/data/audio_store.dart';
import 'package:porta/features/audio/domain/audio_track.dart';
import 'package:porta/features/audio/playback/audio_controller.dart';
import 'package:porta/features/audio/presentation/lyrics_screen.dart';
import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/online/network_gateway.dart';
import 'package:porta/features/online/online_feature.dart';
import 'package:porta/features/online/online_services.dart';

import 'support/fake_audio.dart';
import 'support/fake_online.dart';
import 'support/test_file_access.dart';

AudioTrack track({AudioTags tags = const AudioTags()}) => AudioTrack(
  reference: Uri.file('/music/private folder/My secret file name.mp3'),
  details: FileDetails(name: 'My secret file name.mp3'),
  folder: '/music/private folder',
  duration: const Duration(seconds: 200),
  tags: tags,
);

const tagged = AudioTags(title: 'Song', artist: 'Ada', album: 'Album');

void main() {
  late AudioServices audio;
  late FakeTransport transport;
  late OnlineServices online;

  setUp(() {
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
  });
  tearDown(() => online.dispose());

  Future<void> open(WidgetTester tester, AudioTrack song) async {
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      OnlineScope(
        services: online,
        child: AudioScope(
          services: audio,
          child: MaterialApp(
            theme: portaTheme(Brightness.light),
            home: LyricsScreen(track: song),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  Future<void> tapFind(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('find-lyrics-online')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('asks first, and "Not now" sends nothing', (tester) async {
    await open(tester, track(tags: tagged));
    await tapFind(tester);
    expect(find.byKey(const Key('lyrics-online-consent')), findsOneWidget);
    expect(find.textContaining('lrclib.net'), findsOneWidget);
    await tester.tap(find.text('Not now'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(transport.requests, isEmpty);
    expect(online.store.enabled, isFalse);
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
  }

  Map<String, Object?> found({String synced = '[00:01.00]First found line'}) =>
      {
        'trackName': 'Song',
        'artistName': 'Ada',
        'duration': 200,
        'instrumental': false,
        'syncedLyrics': synced,
        'plainLyrics': 'First found line',
      };

  Future<void> turnOn() async {
    await online.store.setEnabled(true);
    await online.store.setFeature(OnlineFeature.lyrics, true);
  }

  testWidgets('allowing turns on lyrics only; nothing is saved until picked', (
    tester,
  ) async {
    transport.add(jsonAnswer([found()]));
    await open(tester, track(tags: tagged));
    await tapFind(tester);
    await tester.tap(find.byKey(const Key('lyrics-online-allow')));
    await settle(tester);

    expect(online.store.enabled, isTrue);
    expect(online.store.featureOn(OnlineFeature.lyrics), isTrue);
    expect(online.store.featureOn(OnlineFeature.updates), isFalse);
    expect(transport.requests, hasLength(1));
    // The file name and folder never leave the phone.
    final sent = transport.requests.single.toString().toLowerCase();
    expect(sent, isNot(contains('secret')));
    expect(sent, isNot(contains('mp3')));
    expect(sent, isNot(contains('private')));
    expect(find.textContaining('Timed'), findsOneWidget);
    expect(audio.store.hasAddedLyrics(track().reference), isFalse);

    // The preview saves nothing either.
    await tester.tap(find.widgetWithText(ListTile, 'Song'));
    await settle(tester);
    expect(find.textContaining('First found line'), findsOneWidget);
    expect(audio.store.hasAddedLyrics(track().reference), isFalse);

    await tester.tap(find.text('Use these lyrics'));
    await settle(tester);
    // Saved in PORTA, with its source, and shown.
    final saved = audio.store.addedLyricsFor(track().reference);
    expect(saved!.sourceName, 'LRCLIB');
    expect(find.text('First found line'), findsOneWidget);
    expect(find.byKey(const Key('find-lyrics-online')), findsNothing);
  });

  testWidgets('the title and artist can be changed and searched again', (
    tester,
  ) async {
    await turnOn();
    transport
      ..add(jsonAnswer([]))
      ..add(jsonAnswer([found()]));
    await open(tester, track(tags: tagged));
    await tapFind(tester);
    await settle(tester);
    expect(find.byKey(const Key('lyrics-online-consent')), findsNothing);
    expect(find.textContaining('No lyrics found'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('lyrics-title')), 'Other name');
    await tester.enterText(find.byKey(const Key('lyrics-artist')), 'Bob');
    await tester.pump();
    expect(transport.requests, hasLength(1));
    await tester.tap(find.text('Search'));
    await settle(tester);
    expect(transport.requests.last.queryParameters, {
      'track_name': 'Other name',
      'artist_name': 'Bob',
    });
    expect(find.textContaining('Timed'), findsOneWidget);
  });

  String field(WidgetTester tester, String key) =>
      tester.widget<TextField>(find.byKey(Key(key))).controller!.text;

  testWidgets('a song without tags is filled in from its name, and waits', (
    tester,
  ) async {
    await turnOn();
    await open(tester, track());
    await tapFind(tester);
    await settle(tester);
    expect(transport.requests, isEmpty);
    expect(field(tester, 'lyrics-title'), 'My secret file name');
    expect(field(tester, 'lyrics-artist'), '');
    expect(find.textContaining('Filled in from the file name'), findsOneWidget);

    transport.add(jsonAnswer([]));
    await tester.enterText(find.byKey(const Key('lyrics-title')), 'Typed');
    await tester.pump();
    await tester.tap(find.text('Search'));
    await settle(tester);
    expect(transport.requests.single.queryParameters, {'track_name': 'Typed'});
  });

  testWidgets('a guessed artist waits too, even beside a tagged title', (
    tester,
  ) async {
    await turnOn();
    await open(
      tester,
      AudioTrack(
        reference: Uri.file('/music/07 - Ada - Other.mp3'),
        details: FileDetails(name: '07 - Ada - Other.mp3'),
        folder: '/music',
        tags: const AudioTags(title: 'Song'),
      ),
    );
    await tapFind(tester);
    await settle(tester);
    expect(field(tester, 'lyrics-title'), 'Song');
    expect(field(tester, 'lyrics-artist'), 'Ada');
    expect(transport.requests, isEmpty);

    transport.add(jsonAnswer([]));
    await tester.tap(find.text('Search'));
    await settle(tester);
    expect(transport.requests.single.queryParameters, {
      'track_name': 'Song',
      'artist_name': 'Ada',
    });
  });

  testWidgets('searching puts the keyboard away', (tester) async {
    await turnOn();
    await open(tester, track());
    await tapFind(tester);
    await settle(tester);

    for (final search in [
      () => tester.tap(find.text('Search')),
      () => tester.testTextInput.receiveAction(TextInputAction.search),
    ]) {
      await tester.showKeyboard(find.byKey(const Key('lyrics-artist')));
      expect(tester.testTextInput.isVisible, isTrue);
      transport.add(jsonAnswer([]));
      await search();
      await settle(tester);
      expect(tester.testTextInput.isVisible, isFalse);
    }
    expect(transport.requests, hasLength(2));
  });

  testWidgets('being offline says so and saves nothing', (tester) async {
    await turnOn();
    transport.add(const OnlineFailure(OnlineProblem.offline));
    await open(tester, track(tags: tagged));
    await tapFind(tester);
    await settle(tester);
    expect(find.textContaining('Couldn’t connect'), findsOneWidget);
    expect(audio.store.hasAddedLyrics(track().reference), isFalse);
    // The listener can try again.
    transport.add(jsonAnswer([found()]));
    await tester.tap(find.text('Try again'));
    await settle(tester);
    expect(find.textContaining('Timed'), findsOneWidget);
  });

  testWidgets('the button is absent where there are no online services', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      AudioScope(
        services: audio,
        child: MaterialApp(
          home: LyricsScreen(track: track(tags: tagged)),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const Key('find-lyrics-online')), findsNothing);
    expect(find.text('Add offline lyrics'), findsOneWidget);
  });
}
