import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/app/porta_theme.dart';
import 'package:porta/features/audio/audio_services.dart';
import 'package:porta/features/audio/data/audio_store.dart';
import 'package:porta/features/audio/domain/audio_track.dart';
import 'package:porta/features/audio/domain/lyrics.dart';
import 'package:porta/features/audio/playback/audio_controller.dart';
import 'package:porta/features/audio/presentation/lyric_card.dart';
import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/files/file_sharing.dart';

import 'support/fake_audio.dart';
import 'support/test_file_access.dart';

const channel = MethodChannel('porta/file_picker');

final song = AudioTrack(
  reference: Uri.parse('content://songs/one'),
  details: FileDetails(name: 'secret name.mp3'),
  folder: 'Music',
  tags: const AudioTags(title: 'The Song', artist: 'Ada'),
);

void main() {
  late Directory folder;
  late List<MethodCall> calls;
  var answer = true;

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('porta.card');
    calls = [];
    answer = true;
    debugShareAvailable = true;
    final usual = lyricCardFolder;
    lyricCardFolder = () async => folder;
    addTearDown(() {
      lyricCardFolder = usual;
      debugShareAvailable = null;
    });
    TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return answer;
        });
  });
  tearDown(() => folder.delete(recursive: true));

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = AudioStore();
    final audio = AudioServices(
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
    await tester.pumpWidget(
      AudioScope(
        services: audio,
        child: MaterialApp(
          theme: portaTheme(Brightness.light),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => shareLyricLine(
                  context,
                  song,
                  parseLyrics(
                    '[00:01.00]First line\n[00:03.00]\n[00:05.00]Second line',
                  ),
                ),
                child: const Text('go'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
  }

  /// The drawing and writing are real work; the screen's clock is not.
  Future<void> work(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 200 && !done(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();
  }

  testWidgets('pick a line, see the card, share the picture', (tester) async {
    await open(tester);
    // The heading and the two lines with words: the empty one is left out.
    expect(find.byType(ListTile), findsNWidgets(3));
    await tester.tap(find.text('Second line'));
    await tester.pumpAndSettle();
    final card = find.byType(LyricCard);
    for (final text in ['Second line', 'The Song', 'Ada']) {
      expect(
        find.descendant(of: card, matching: find.text(text)),
        findsOneWidget,
      );
    }
    expect(find.textContaining('secret'), findsNothing);
    expect(calls, isEmpty);

    await tester.tap(find.text('Share'));
    await work(tester, () => calls.isNotEmpty);

    expect(calls.single.method, 'shareFiles');
    final file = File('${folder.path}/lyric.png');
    expect((calls.single.arguments as Map)['uris'], [file.uri.toString()]);
    // A PNG, three times the card's size.
    final bytes = file.readAsBytesSync();
    expect(bytes.sublist(0, 4), [137, 80, 78, 71]);
    final header = ByteData.sublistView(bytes, 16, 24);
    expect((header.getUint32(0), header.getUint32(4)), (1080, 1350));
  });

  testWidgets('cancelling shares and writes nothing', (tester) async {
    await open(tester);
    await tester.tap(find.text('First line'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(calls, isEmpty);
    expect(folder.listSync(), isEmpty);
  });

  testWidgets('a share that does not open is said', (tester) async {
    answer = false;
    await open(tester);
    await tester.tap(find.text('First line'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Share'));
    await work(tester, () => find.byType(SnackBar).evaluate().isNotEmpty);
    expect(find.textContaining('share sheet'), findsOneWidget);
  });

  testWidgets('a long line shrinks to fit the card', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: LyricCard(line: 'la ' * 300, title: 'T' * 200),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    final card = tester.getRect(find.byType(LyricCard));
    expect(card.size, const Size(360, 450));
    final words = tester.getRect(find.textContaining('la la'));
    expect(words.top, greaterThan(card.top));
    expect(words.bottom, lessThan(card.bottom));
  });
}
