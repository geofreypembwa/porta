import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/app/porta_theme.dart';
import 'package:porta/features/audio/audio_services.dart';
import 'package:porta/features/audio/data/audio_library.dart';
import 'package:porta/features/audio/data/audio_store.dart';
import 'package:porta/features/audio/data/lyrics_file.dart';
import 'package:porta/features/audio/domain/audio_track.dart';
import 'package:porta/features/audio/domain/lyrics.dart';
import 'package:porta/features/audio/domain/tag_reader.dart';
import 'package:porta/features/audio/playback/audio_controller.dart';
import 'package:porta/features/audio/presentation/lyrics_screen.dart';
import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/library/local_library.dart';

import 'support/fake_audio.dart';
import 'support/test_file_access.dart';

void main() {
  late Directory folder;

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('porta.lyrics');
  });
  tearDown(() => folder.delete(recursive: true));

  String path(String name) => '${folder.path}/$name';

  test('writes Song.lrc beside Song.mp3 and leaves the song alone', () async {
    final song = File(path('Song.mp3'))..writeAsBytesSync([1, 2, 3]);
    expect(
      await saveLyricsBeside(song.path, '[00:01.00]Héllo\n'),
      LyricsFileResult.saved,
    );
    expect(File(path('Song.lrc')).readAsStringSync(), '[00:01.00]Héllo\n');
    expect(song.readAsBytesSync(), [1, 2, 3]);
  });

  test('a lyrics file that is there is left as it is', () async {
    for (final name in ['A.lrc', 'B.LRC']) {
      File(path(name)).writeAsStringSync('mine');
      final song = path('${name[0]}.mp3');
      expect(await saveLyricsBeside(song, 'other'), LyricsFileResult.exists);
      expect(File(path(name)).readAsStringSync(), 'mine');
    }
    // A link to somewhere else is not written through, even a broken one.
    Link(path('C.lrc')).createSync(path('elsewhere.txt'));
    expect(
      await saveLyricsBeside(path('C.mp3'), 'other'),
      LyricsFileResult.exists,
    );
    expect(File(path('elsewhere.txt')).existsSync(), isFalse);
  });

  test('a folder that cannot be written to says so', () async {
    expect(
      await saveLyricsBeside(path('gone/Song.mp3'), 'words'),
      LyricsFileResult.failed,
    );
  });

  test('a dot in a folder name is not an extension', () {
    expect(lyricsPathBase('/m/a.b/song'), '/m/a.b/song');
    expect(lyricsPathBase('/m/a.b/song.mp3'), '/m/a.b/song');
    expect(lyricsPathBase('/m/.hidden'), '/m/.hidden');
  });

  test('the file carries the timing set for the song', () {
    final lyrics = parseLyrics('[00:01.00]One\n[01:05.50]Two\n[01:07.00]');
    expect(
      formatLrc(lyrics, const LyricsTiming(Duration(milliseconds: 500))),
      '[00:01.50]One\n[01:06.00]Two\n[01:07.50]\n',
    );
    // A shift past the start stops at it.
    expect(
      formatLrc(lyrics, const LyricsTiming(Duration(seconds: -5))),
      startsWith('[00:00.00]One\n'),
    );
    expect(formatLrc(parseLyrics('Only words\nMore')), 'Only words\nMore\n');
  });

  testWidgets('the Lyrics screen saves the file, and only once', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1200);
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
    final track = AudioTrack(
      reference: Uri.file(path('Song.mp3')),
      details: FileDetails(name: 'Song.mp3'),
      folder: folder.path,
      tags: const AudioTags(title: 'Song'),
    );
    await store.addMusicFolder(folder.path);
    final library = AudioLibrary(
      store: store,
      library: LocalLibrary(),
      source: AudioLibrarySource.musicFolders,
      readTags: (path, {artwork = false}) async => ParsedAudio.empty,
      folderExists: (folder) async => true,
      listFolder: (folder) => Stream.fromIterable([track]),
    );
    audio.useLibrary(library);
    await library.reload();
    await store.setAddedLyrics(track.reference, '[00:01.00]Saved line');
    await tester.pumpWidget(
      AudioScope(
        services: audio,
        child: MaterialApp(
          theme: portaTheme(Brightness.light),
          home: LyricsScreen(track: track),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Saved line'), findsOneWidget);

    Future<void> save() async {
      await tester.tap(find.byTooltip('Lyrics options'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save lyrics file'));
      // The write is real, the screen's clock is not: give each a turn.
      for (var i = 0; i < 30; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      await tester.pumpAndSettle();
    }

    await store.setLyricsOffset(
      track.reference,
      const Duration(milliseconds: 500),
    );
    await tester.pumpAndSettle();
    await save();
    expect(find.text('Saved a lyrics file beside the song.'), findsOneWidget);
    expect(File(path('Song.lrc')).readAsStringSync(), '[00:01.50]Saved line\n');
    // The shift is in the times now, so PORTA does not add it again.
    expect(store.lyricsTiming(track.reference).isNone, isTrue);
    expect(
      store.addedLyricsFor(track.reference)!.text,
      '[00:01.50]Saved line\n',
    );

    // A file that is there is replaced only once the listener agrees.
    File(path('Song.lrc')).writeAsStringSync('changed by hand');
    await save();
    expect(find.text('Replace Song.lrc?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(File(path('Song.lrc')).readAsStringSync(), 'changed by hand');
    expect(File(path('Song.lrc.bak')).existsSync(), isFalse);

    await save();
    await tester.tap(find.text('Replace'));
    for (var i = 0; i < 60; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    await tester.pumpAndSettle();
    expect(File(path('Song.lrc')).readAsStringSync(), '[00:01.50]Saved line\n');
    expect(File(path('Song.lrc.bak')).readAsStringSync(), 'changed by hand');
  });

  testWidgets(
    'adding to the song file asks first, and keeps the timing right',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1200);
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
      // MPEG frames, which is all the writer asks of an MP3 without a tag.
      final sound = [
        for (var i = 0; i < 200; i++) ...[
          0xff,
          0xfb,
          0x90,
          0,
          i & 255,
          0,
          0,
          0,
        ],
      ];
      final song = File(path('Song.mp3'))..writeAsBytesSync(sound);
      final track = AudioTrack(
        reference: song.uri,
        details: FileDetails(name: 'Song.mp3'),
        folder: folder.path,
        tags: const AudioTags(title: 'Song'),
      );
      await store.addMusicFolder(folder.path);
      final library = AudioLibrary(
        store: store,
        library: LocalLibrary(),
        source: AudioLibrarySource.musicFolders,
        readTags: (path, {artwork = false}) async => ParsedAudio.empty,
        folderExists: (folder) async => true,
        listFolder: (folder) => Stream.fromIterable([track]),
      );
      audio.useLibrary(library);
      await library.reload();
      await store.setAddedLyrics(track.reference, '[00:01.00]Added line');
      await store.setLyricsOffset(track.reference, const Duration(seconds: 2));
      await tester.pumpWidget(
        AudioScope(
          services: audio,
          child: MaterialApp(
            theme: portaTheme(Brightness.light),
            home: LyricsScreen(track: track),
          ),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> choose(String button) async {
        await tester.tap(find.byTooltip('Lyrics options'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Add lyrics to song file'));
        await tester.pumpAndSettle();
        await tester.tap(find.text(button));
        // Writing and checking take many real reads, each needing its turn.
        final answered = find.textContaining('to the song file.');
        for (var i = 0; i < (button == 'Cancel' ? 150 : 600); i++) {
          if (answered.evaluate().isNotEmpty) break;
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump(const Duration(milliseconds: 20));
        }
        await tester.pumpAndSettle();
      }

      await choose('Cancel');
      expect(find.text('Adding the lyrics…'), findsNothing);
      expect(find.textContaining('to the song file.'), findsNothing);
      expect(song.readAsBytesSync(), sound);

      await choose('Change the file');
      expect(find.text('Added the lyrics to the song file.'), findsOneWidget);
      expect(
        latin1.decode(song.readAsBytesSync()),
        contains(latin1.decode(sound)),
      );
      expect(song.lengthSync(), greaterThan(sound.length));
      expect(store.lyricsTiming(track.reference).isNone, isTrue);
      expect(
        store.addedLyricsFor(track.reference)!.text,
        '[00:03.00]Added line\n',
      );
    },
  );
}
