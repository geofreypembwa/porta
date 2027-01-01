import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/features/files/any_file_screen.dart';
import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/files/file_router.dart';
import 'package:porta/features/files/viewer_for.dart';
import 'package:porta/features/media/clip_player.dart';
import 'package:porta/features/media/clip_screen.dart';

import 'audio_controller_test.dart' show Harness, song;
import 'support/test_file_access.dart';

class _Player implements ClipPlayer {
  final calls = <String>[];
  Duration at = Duration.zero;
  bool playing = false;
  bool refuses = false;

  @override
  Future<Duration> open(String path) async {
    calls.add('open $path');
    if (refuses) throw PlatformException(code: 'clip_failed');
    return const Duration(seconds: 65);
  }

  @override
  Future<void> play() async {
    calls.add('play');
    playing = true;
  }

  @override
  Future<void> pause() async {
    calls.add('pause');
    playing = false;
  }

  @override
  Future<void> seek(Duration position) async {
    calls.add('seek ${position.inSeconds}');
    at = position;
  }

  @override
  Future<ClipState> state() async => (position: at, playing: playing);

  @override
  Future<void> close() async => calls.add('close');
}

class _Path implements FileAccess, DocumentPathAccess {
  int released = 0;

  @override
  Future<Uint8List> readPrefix(int length) async => Uint8List(0);

  @override
  Future<Uint8List> readAll({required int maxBytes}) async => Uint8List(0);

  @override
  Future<DocumentPathLease> openDocumentPath() async =>
      DocumentPathLease('/copy/note.amr', release: () async => released++);
}

void main() {
  test('voice notes and MIDI are known by how they begin', () async {
    Future<FileRoute> route(String name, List<int> bytes) =>
        routeFile(memorySelection(name, bytes));
    ClipKind kind(FileRoute route) => (route as ClipRoute).kind;
    expect(kind(await route('a.amr', ascii.encode('#!AMR\n<'))), ClipKind.amr);
    expect(
      kind(await route('shared', ascii.encode('#!AMR-WB\n<'))),
      ClipKind.amr,
    );
    expect(
      kind(await route('song.mid', [...ascii.encode('MThd'), 0, 0, 0, 6])),
      ClipKind.midi,
    );
    final phone = [0, 0, 0, 24, ...ascii.encode('ftyp3gp4'), 0, 0, 0, 0];
    expect(kind(await route('memo.3ga', phone)), ClipKind.amr);
    expect(await route('film.3gp', phone), isA<MediaRoute>());
  });

  test('only Android gets the player', () async {
    final file = memorySelection('a.amr', ascii.encode('#!AMR\n<'));
    Widget? open() =>
        viewerFor(const ClipRoute(ClipKind.amr), file, () async => null);
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(open(), isA<ClipScreen>());
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    expect(open(), isA<AnyFileScreen>());
  });

  test('a list knows them by name or type', () {
    ClipKind? of(String name, [String? type]) =>
        clipKindOf(FileDetails(name: name, mimeType: type));
    expect(of('a.AMR'), ClipKind.amr);
    expect(of('memo.3ga'), ClipKind.amr);
    expect(of('tune.midi'), ClipKind.midi);
    expect(of('shared', 'audio/midi'), ClipKind.midi);
    expect(of('song.mp3', 'audio/mpeg'), isNull);
  });

  test('tapped in the Audio library, it opens in its own player', () async {
    final harness = Harness();
    addTearDown(harness.controller.dispose);
    final shown = <(String, ClipKind)>[];
    final left = Completer<void>();
    harness.controller.openClip = (file, kind) {
      shown.add((file.details.name, kind));
      return left.future;
    };
    final list = [song('one.mp3'), song('note.amr'), song('two.mp3')];

    await harness.controller.playTracks(list, start: 0);
    await pumpEventQueue();
    expect(harness.controller.playing, isTrue);
    await harness.controller.playTracks(list, start: 1);
    expect(shown, [('note.amr', ClipKind.amr)]);
    // The music stays queued, and stops so the note can be heard.
    expect(harness.controller.track?.filename, 'one.mp3');
    expect(harness.controller.playing, isFalse);
    expect(harness.released, isEmpty);
    left.complete();
    await pumpEventQueue();
    expect(harness.released, ['note.amr']);

    // The queue moving on to it passes over it.
    await harness.controller.next();
    await pumpEventQueue();
    expect(harness.controller.track?.filename, 'two.mp3');
    expect(harness.players.map((player) => player.file.details.name), [
      'one.mp3',
      'two.mp3',
    ]);
    expect(shown, hasLength(1));

    // Chosen on its own, as from a file's menu or Continue.
    await harness.controller.playTracks([song('tune.mid')]);
    expect(shown.last, ('tune.mid', ClipKind.midi));
  });

  test('without a second player it is tried like any song', () async {
    final harness = Harness();
    addTearDown(harness.controller.dispose);
    await harness.controller.playTracks([song('note.amr')], start: 0);
    expect(harness.players, hasLength(1));
  });

  testWidgets('it plays, pauses, returns to the start and lets go', (
    tester,
  ) async {
    final player = _Player();
    final access = _Path();
    await tester.pumpWidget(
      MaterialApp(
        home: ClipScreen(
          file: SelectedFile(
            details: const FileDetails(name: 'note.amr'),
            access: access,
          ),
          kind: ClipKind.amr,
          player: player,
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(player.calls, ['open /copy/note.amr', 'play']);
    expect(find.text('0:00 / 1:05'), findsOneWidget);

    player.at = const Duration(seconds: 30);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('0:30 / 1:05'), findsOneWidget);
    await tester.tap(find.byTooltip('Pause'));
    await tester.pump();
    expect(player.playing, isFalse);

    // Left while it plays: it stops.
    await tester.tap(find.byTooltip('Play'));
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(player.playing, isFalse);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);

    // It runs to the end.
    await tester.tap(find.byTooltip('Play'));
    await tester.pump();
    player
      ..at = const Duration(seconds: 65)
      ..playing = false;
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(player.calls, contains('seek 0'));
    expect(find.text('0:00 / 1:05'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(player.calls.last, 'close');
    expect(access.released, 1);
  });

  testWidgets('a sound Android refuses says so', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: ClipScreen(
          file: SelectedFile(
            details: const FileDetails(name: 'note.amr'),
            access: _Path(),
          ),
          kind: ClipKind.amr,
          player: _Player()..refuses = true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('This sound could not be played.'), findsOneWidget);
  });

  testWidgets('the Android player speaks the channel Kotlin answers', (
    tester,
  ) async {
    const channel = MethodChannel('porta/clip');
    final calls = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      calls.add('${call.method} ${call.arguments}');
      return switch (call.method) {
        'open' => 2000,
        'state' => {'position': 500, 'playing': true},
        _ => null,
      };
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    final player = AndroidClipPlayer();
    expect(await player.open('/a.mid'), const Duration(seconds: 2));
    await player.play();
    await player.seek(const Duration(seconds: 1));
    final state = await player.state();
    expect(state.position, const Duration(milliseconds: 500));
    expect(state.playing, isTrue);
    await player.pause();
    await player.close();
    expect(calls, [
      'open {path: /a.mid}',
      'play null',
      'seek {position: 1000}',
      'state null',
      'pause null',
      'close null',
    ]);
  });
}
