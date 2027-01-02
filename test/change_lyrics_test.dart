import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/app/porta_theme.dart';
import 'package:porta/features/audio/audio_services.dart';
import 'package:porta/features/audio/data/audio_library.dart';
import 'package:porta/features/audio/data/audio_store.dart';
import 'package:porta/features/audio/data/json_file.dart';
import 'package:porta/features/audio/data/lyrics_file.dart';
import 'package:porta/features/audio/domain/audio_track.dart';
import 'package:porta/features/audio/domain/lyrics.dart';
import 'package:porta/features/audio/domain/tag_reader.dart';
import 'package:porta/features/audio/playback/audio_controller.dart';
import 'package:porta/features/audio/presentation/now_playing_screen.dart';
import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/library/local_library.dart';

import 'support/fake_audio.dart';
import 'support/test_file_access.dart';

final _track = AudioTrack(
  reference: Uri.file('/music/Song.mp3'),
  details: FileDetails(name: 'Song.mp3'),
  folder: '/music',
  tags: const AudioTags(title: 'Song', lyrics: '[00:00.00]Inside words'),
);

const _added = '[00:00.00]Added words';
const _inFile = '[00:00.00]File words';

/// A library holding [_track], with a lyrics file beside it when [file] says.
Future<(AudioServices, AudioLibrary)> _audio({String? Function()? file}) async {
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
  await store.addMusicFolder('/music');
  final library = AudioLibrary(
    store: store,
    library: LocalLibrary(),
    source: AudioLibrarySource.musicFolders,
    readTags: (path, {artwork = false}) async => ParsedAudio.empty,
    folderExists: (folder) async => true,
    listFolder: (folder) => Stream.fromIterable([_track]),
    readLyrics: (path) async =>
        path.endsWith('.lrc') ? (file == null ? _inFile : file()) : null,
  );
  audio.useLibrary(library);
  await library.reload();
  return (audio, library);
}

Widget _app(AudioServices audio, Widget home) => AudioScope(
  services: audio,
  child: MaterialApp(theme: portaTheme(Brightness.light), home: home),
);

void main() {
  group('replacing a lyrics file', () {
    late Directory folder;

    setUp(() async {
      folder = await Directory.systemTemp.createTemp('porta.replace');
    });
    tearDown(() => folder.delete(recursive: true));

    String path(String name) => '${folder.path}/$name';
    String read(String name) => File(path(name)).readAsStringSync();
    List<String> names() =>
        [for (final entity in folder.listSync()) entity.uri.pathSegments.last]
          ..sort();

    Future<LyricsFileResult> replace(String text, {String song = 'Song.mp3'}) =>
        saveLyricsBeside(path(song), text, replace: true);

    test('keeps each old file as a backup of its own', () async {
      File(path('Song.lrc')).writeAsStringSync('one');
      File(path('Song.lrc.bak')).writeAsStringSync('from before');

      expect(await replace('two'), LyricsFileResult.replaced);
      expect(await replace('three'), LyricsFileResult.replaced);

      expect(read('Song.lrc'), 'three');
      expect(read('Song.lrc.bak'), 'from before');
      expect(read('Song.lrc.2.bak'), 'one');
      expect(read('Song.lrc.3.bak'), 'two');
      expect(names(), hasLength(4), reason: 'no temporary file is left');
    });

    test('a copy that reads back wrong changes nothing', () async {
      File(path('Song.lrc')).writeAsStringSync('mine');
      expect(
        await saveLyricsBeside(
          path('Song.mp3'),
          'other',
          replace: true,
          tamper: (copy) => copy.writeAsString('oth'),
        ),
        LyricsFileResult.failed,
      );
      expect(read('Song.lrc'), 'mine');
      expect(names(), ['Song.lrc']);
    });

    test('with no room for a backup name the old file stays', () async {
      // The name itself fits in a folder; with ".bak" after it, it does not.
      final name = 'a' * 249;
      File(path('$name.lrc')).writeAsStringSync('mine');
      expect(
        await replace('other', song: '$name.mp3'),
        LyricsFileResult.failed,
      );
      expect(read('$name.lrc'), 'mine');
      expect(names(), ['$name.lrc']);
    });

    test('a link is not replaced, nor what it points to', () async {
      File(path('elsewhere.txt')).writeAsStringSync('theirs');
      Link(path('Song.lrc')).createSync(path('elsewhere.txt'));
      expect(await replace('other'), LyricsFileResult.exists);
      expect(Link(path('Song.lrc')).targetSync(), path('elsewhere.txt'));
      expect(read('elsewhere.txt'), 'theirs');
      expect(names(), ['Song.lrc', 'elsewhere.txt']);
    });

    test('a file too large to be lyrics is left alone', () async {
      File(path('Song.lrc'))
          .writeAsBytesSync(Uint8List(maxReplacedLyricsBytes + 1));
      expect(await replace('other'), LyricsFileResult.exists);
      expect(File(path('Song.lrc')).lengthSync(), maxReplacedLyricsBytes + 1);
      expect(names(), ['Song.lrc']);
    });

    test('a .LRC file is replaced under its own name', () async {
      File(path('Song.LRC')).writeAsBytesSync(latin1.encode('caf\xe9'));
      expect(await replace('new'), LyricsFileResult.replaced);
      expect(read('Song.LRC'), 'new');
      // The old bytes as they were, not as PORTA would have read them.
      expect(File(path('Song.LRC.bak')).readAsBytesSync(), [99, 97, 102, 233]);
      expect(names(), ['Song.LRC', 'Song.LRC.bak']);
    });
  });

  group('which lyrics show', () {
    Future<List<String>> shown(AudioLibrary library) async => [
      for (final line in (await library.lyrics(_track))!.lines) line.text,
    ];

    Future<List<String>> found(AudioLibrary library) async => [
      for (final (_, line) in await library.searchLyrics('words')) line,
    ];

    test('the chosen ones, on the screen and in search alike', () async {
      final (audio, library) = await _audio();
      await audio.store.setAddedLyrics(_track.reference, _added);
      expect(await shown(library), ['Added words']);
      expect(await found(library), ['Added words']);

      await audio.store.setLyricsSource(_track.reference, LyricsSource.file);
      expect(await shown(library), ['File words']);
      expect(await found(library), ['File words']);
      expect(await library.lyricsShownFrom(_track), LyricsSource.file);

      await audio.store.setLyricsSource(_track.reference, LyricsSource.song);
      expect(await shown(library), ['Inside words']);
      expect(await found(library), ['Inside words']);
    });

    test('the usual order when the chosen ones are gone', () async {
      String? file = _inFile;
      final (audio, library) = await _audio(file: () => file);
      await audio.store.setAddedLyrics(_track.reference, _added);
      await audio.store.setLyricsSource(_track.reference, LyricsSource.file);
      file = null;
      expect(await shown(library), ['Added words']);
      expect(await found(library), ['Added words']);
    });

    test('newly added words, whatever was chosen before', () async {
      final (audio, library) = await _audio();
      await audio.store.setLyricsSource(_track.reference, LyricsSource.song);
      await audio.store.setAddedLyrics(_track.reference, _added);
      expect(audio.store.lyricsSource(_track.reference), isNull);
      expect(await shown(library), ['Added words']);
    });

    test('the choice is still there after a restart', () async {
      final folder = await Directory.systemTemp.createTemp('porta.choice');
      addTearDown(() => folder.delete(recursive: true));
      final saved = JsonFile(
        () async => File('${folder.path}/audio.json'),
        maxBytes: 1 << 20,
      );
      final store = AudioStore(data: saved);
      await store.load();
      await store.setLyricsSource(_track.reference, LyricsSource.song);
      await store.flush();

      final again = AudioStore(data: saved);
      await again.load();
      expect(again.lyricsSource(_track.reference), LyricsSource.song);
    });
  });

  group('Change lyrics', () {
    void tall(WidgetTester tester) {
      tester.view.physicalSize = const Size(800, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
    }

    Future<void> change(WidgetTester tester) async {
      await tester.tap(find.byTooltip('Lyrics options'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Change lyrics'));
      await tester.pumpAndSettle();
    }

    Future<void> tap(WidgetTester tester, String text) async {
      await tester.tap(find.text(text));
      await tester.pumpAndSettle();
    }

    testWidgets('each source is previewed, then used', (tester) async {
      tall(tester);
      final (audio, _) = await _audio();
      await audio.store.setAddedLyrics(_track.reference, _added);
      await tester.pumpWidget(_app(audio, LyricsScreen(track: _track)));
      await tester.pumpAndSettle();
      expect(find.text('Added words'), findsOneWidget);

      await change(tester);
      expect(find.text('Added in PORTA'), findsOneWidget);
      expect(find.text('Inside the song'), findsOneWidget);

      // Looking at one changes nothing.
      await tap(tester, 'Lyrics file');
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(audio.store.lyricsSource(_track.reference), isNull);

      await tap(tester, 'Lyrics file');
      await tap(tester, 'Use these lyrics');
      expect(find.text('File words'), findsOneWidget);
      expect(find.text('Added words'), findsNothing);
      // Nothing was removed to get there.
      expect(audio.store.addedLyricsFor(_track.reference)!.text, _added);

      await change(tester);
      await tap(tester, 'Added in PORTA');
      await tap(tester, 'Use these lyrics');
      expect(find.text('Added words'), findsOneWidget);

      await change(tester);
      await tap(tester, 'Use the original');
      expect(find.text('File words'), findsOneWidget);
    });

    testWidgets('an opened file is previewed before it replaces any', (
      tester,
    ) async {
      tall(tester);
      final (audio, _) = await _audio();
      await audio.store.setAddedLyrics(_track.reference, _added);
      final picked = SelectedFile(
        details: FileDetails(name: 'other.lrc'),
        access: TestFileAccess(utf8.encode('[00:00.00]Picked words')),
        reference: Uri.file('/music/other.lrc'),
      );
      await tester.pumpWidget(
        _app(audio, LyricsScreen(track: _track, pickFile: () async => picked)),
      );
      await tester.pumpAndSettle();

      await change(tester);
      await tap(tester, 'Open a file');
      expect(find.textContaining('Picked words'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(audio.store.addedLyricsFor(_track.reference)!.text, _added);

      await tap(tester, 'Open a file');
      await tap(tester, 'Use these lyrics');
      expect(find.text('Picked words'), findsOneWidget);
      expect(
        audio.store.addedLyricsFor(_track.reference)!.sourceName,
        'other.lrc',
      );
    });

    testWidgets('Now Playing and its settings follow the choice', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final (audio, _) = await _audio();
      await audio.store.setAddedLyrics(
        _track.reference,
        _added,
        sourceName: 'mine.lrc',
      );
      // The record turns while a song plays, so the screen never settles.
      Future<void> turn() async {
        for (var i = 0; i < 20; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
      }

      unawaited(audio.controller.playTracks([_track]));
      await tester.pumpWidget(_app(audio, const NowPlayingScreen()));
      await turn();
      expect(find.text('Added words'), findsWidgets);

      await audio.store.setLyricsSource(_track.reference, LyricsSource.file);
      await turn();
      expect(find.text('File words'), findsWidgets);
      expect(find.text('Added words'), findsNothing);

      await tester.tap(find.byTooltip('Lyrics'));
      await turn();
      await tester.tap(find.byTooltip('Lyrics settings'));
      await turn();
      expect(find.textContaining('Lyrics for this song'), findsOneWidget);
      expect(find.textContaining('mine.lrc'), findsNothing);
    });
  });
}
