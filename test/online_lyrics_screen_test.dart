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

  testWidgets('allowing turns on lyrics only, searches and shows the lines', (
    tester,
  ) async {
    transport.add(
      jsonAnswer({
        'artistName': 'Ada',
        'duration': 200,
        'instrumental': false,
        'syncedLyrics': '[00:01.00]First found line\n[00:05.00]Second line',
        'plainLyrics': 'First found line\nSecond line',
      }),
    );
    await open(tester, track(tags: tagged));
    await tapFind(tester);
    await tester.tap(find.byKey(const Key('lyrics-online-allow')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));

    expect(online.store.enabled, isTrue);
    expect(online.store.featureOn(OnlineFeature.lyrics), isTrue);
    expect(online.store.featureOn(OnlineFeature.updates), isFalse);
    expect(transport.requests, hasLength(1));
    // The file name and folder never leave the phone.
    final sent = transport.requests.single.toString().toLowerCase();
    expect(sent, isNot(contains('secret')));
    expect(sent, isNot(contains('mp3')));
    expect(sent, isNot(contains('private')));
    // Saved in PORTA, with its source, and shown.
    final saved = audio.store.addedLyricsFor(track().reference);
    expect(saved!.sourceName, 'LRCLIB');
    expect(find.text('First found line'), findsOneWidget);
    expect(find.byKey(const Key('find-lyrics-online')), findsNothing);
  });

  testWidgets('with it already on, one tap searches without asking', (
    tester,
  ) async {
    await online.store.setEnabled(true);
    await online.store.setFeature(OnlineFeature.lyrics, true);
    await online.store.setFeature(OnlineFeature.lyrics, true);
    transport.add(jsonAnswer({}, status: 404));
    transport.add(jsonAnswer([]));
    await open(tester, track(tags: tagged));
    await tapFind(tester);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const Key('lyrics-online-consent')), findsNothing);
    expect(transport.requests, hasLength(2));
    expect(find.text('No lyrics found for this song online.'), findsOneWidget);
    expect(audio.store.hasAddedLyrics(track().reference), isFalse);
  });

  testWidgets('a song without title and artist is not looked up', (
    tester,
  ) async {
    await online.store.setEnabled(true);
    await online.store.setFeature(OnlineFeature.lyrics, true);
    await open(tester, track());
    await tapFind(tester);
    expect(find.textContaining('no title or artist'), findsOneWidget);
    expect(find.byKey(const Key('lyrics-online-consent')), findsNothing);
    expect(transport.requests, isEmpty);
  });

  testWidgets('being offline says so and saves nothing', (tester) async {
    await online.store.setEnabled(true);
    await online.store.setFeature(OnlineFeature.lyrics, true);
    transport.add(const OnlineFailure(OnlineProblem.offline));
    await open(tester, track(tags: tagged));
    await tapFind(tester);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('Couldn’t connect'), findsOneWidget);
    expect(audio.store.hasAddedLyrics(track().reference), isFalse);
    // The button comes back so the listener can try again.
    expect(find.byKey(const Key('find-lyrics-online')), findsOneWidget);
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
