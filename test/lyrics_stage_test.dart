import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/app/porta_theme.dart';
import 'package:porta/features/audio/audio_services.dart';
import 'package:porta/features/audio/data/audio_library.dart';
import 'package:porta/features/audio/data/audio_store.dart';
import 'package:porta/features/audio/domain/audio_track.dart';
import 'package:porta/features/audio/domain/lyrics.dart';
import 'package:porta/features/audio/playback/audio_controller.dart';
import 'package:porta/features/audio/presentation/lyrics_stage_screen.dart';
import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/library/local_library.dart';
import 'package:porta/shared/keep_awake.dart';

import 'support/fake_audio.dart';
import 'support/test_file_access.dart';

AudioTrack song(String name) => AudioTrack(
  reference: Uri.parse('content://songs/$name'),
  details: FileDetails(name: '$name.mp3'),
  folder: 'Music',
  tags: AudioTags(title: name),
);

final timed = parseLyrics(
  '[00:00.00]Line one\n[00:10.00]Line two\n[00:20.00]Line three\n'
  '[00:30.00]',
);

class _SlowLibrary extends AudioLibrary {
  _SlowLibrary(AudioStore store, this.answer)
    : super(
        store: store,
        library: LocalLibrary(),
        source: AudioLibrarySource.musicFolders,
      );

  final Future<Lyrics?> answer;

  @override
  Future<Lyrics?> lyrics(AudioTrack track) => answer;
}

void main() {
  late AudioServices audio;
  late FakePlayer player;
  late List<bool> awake;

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
        createPlayer: (file) => player = FakePlayer(file),
      ),
    );
    awake = [];
    final apply = KeepAwake.apply;
    KeepAwake.apply = (on) async => awake.add(on);
    addTearDown(() => KeepAwake.apply = apply);
  });

  Future<void> show(WidgetTester tester, Lyrics lyrics, {Size? size}) async {
    tester.view.physicalSize = size ?? const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    unawaited(audio.controller.playTracks([song('First'), song('Second')]));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpWidget(
      AudioScope(
        services: audio,
        child: MaterialApp(
          theme: portaTheme(Brightness.light),
          home: LyricsStageScreen(track: song('First'), lyrics: lyrics),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }

  /// The playback position, as the engine would report it.
  Future<void> at(WidgetTester tester, Duration position) async {
    await audio.controller.seek(position);
    await tester.pump(const Duration(milliseconds: 100));
  }

  String current(WidgetTester tester) =>
      tester.widget<Text>(find.byKey(const Key('lyrics-stage-current'))).data!;

  double controls(WidgetTester tester) => tester
      .widget<AnimatedOpacity>(find.byKey(const Key('lyrics-stage-controls')))
      .opacity;

  testWidgets('shows the line being sung and its neighbours', (tester) async {
    await show(tester, timed);
    await at(tester, const Duration(seconds: 12));
    expect(current(tester), 'Line two');
    expect(find.text('Line one'), findsOneWidget);
    expect(find.text('Line three'), findsOneWidget);
    // The timing set for the song applies here too.
    await audio.store.setLyricsOffset(
      song('First').reference,
      const Duration(seconds: 5),
    );
    await tester.pump();
    expect(current(tester), 'Line one');
  });

  testWidgets('tapping a neighbour plays from it', (tester) async {
    await show(tester, timed);
    await at(tester, const Duration(seconds: 12));
    await tester.tap(find.text('Line three'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(player.seeks.last, const Duration(seconds: 20));
    expect(current(tester), 'Line three');
    // The gap after it is shown as music.
    expect(find.text('♪'), findsOneWidget);
  });

  testWidgets('controls fade while playing and a tap brings them back', (
    tester,
  ) async {
    await show(tester, timed);
    expect(controls(tester), 1);
    await tester.pump(const Duration(seconds: 4));
    expect(controls(tester), 0);
    // Faded buttons do not take taps by surprise.
    await tester.tap(find.byTooltip('Pause'), warnIfMissed: false);
    await tester.pump(const Duration(milliseconds: 300));
    expect(audio.controller.playing, isTrue);
    expect(controls(tester), 1);

    // Paused, they stay.
    await tester.tap(find.byTooltip('Pause'));
    await tester.pump(const Duration(seconds: 5));
    expect(audio.controller.playing, isFalse);
    expect(controls(tester), 1);
  });

  testWidgets('the screen stays on only while the song plays', (tester) async {
    await show(tester, timed);
    expect(awake, [true]);
    await audio.controller.pause();
    await tester.pump();
    expect(awake, [true, false]);
    await audio.controller.play();
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    expect(awake, [true, false, true, false]);
    await audio.controller.pause();
  });

  testWidgets('the next song’s screen does not keep the old words', (
    tester,
  ) async {
    // The next song's lyrics take a while to read.
    final reading = Completer<Lyrics?>();
    audio.useLibrary(_SlowLibrary(audio.store, reading.future));
    await show(tester, timed);
    await at(tester, const Duration(seconds: 12));
    await tester.tap(find.byTooltip('Next'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Line two'), findsNothing);
    reading.complete(parseLyrics('[00:00.00]Next song’s line'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Next song’s line'), findsOneWidget);
    await audio.controller.pause();
  });

  testWidgets('plain lyrics are all there to scroll, even in landscape', (
    tester,
  ) async {
    final plain = parseLyrics(
      [for (var i = 1; i <= 40; i++) 'Plain $i'].join('\n'),
    );
    await show(tester, plain, size: const Size(915, 412));
    expect(find.text('Plain 1'), findsOneWidget);
    await tester.drag(
      find.byKey(const Key('lyrics-stage')),
      const Offset(0, -2000),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(tester.getTopLeft(find.text('Plain 40')).dy, lessThan(412));
    expect(tester.takeException(), isNull);
    await audio.controller.pause();
  });
}
