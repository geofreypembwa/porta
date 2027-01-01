import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/features/audio/audio_services.dart';
import 'package:porta/features/audio/data/audio_library.dart';
import 'package:porta/features/audio/data/audio_store.dart';
import 'package:porta/features/audio/domain/audio_track.dart';
import 'package:porta/features/audio/domain/tag_reader.dart';
import 'package:porta/features/audio/playback/audio_controller.dart';
import 'package:porta/features/audio/presentation/audio_common.dart';
import 'package:porta/features/audio/presentation/queue_screen.dart';
import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/library/local_library.dart';

import 'support/fake_audio.dart';
import 'support/test_file_access.dart';

Future<void> settle() async {
  for (var i = 0; i < 8; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

AudioTrack track(
  String name, {
  String scheme = 'file',
  String? folder,
  AudioTags tags = AudioTags.empty,
}) => AudioTrack(
  reference: scheme == 'file'
      ? Uri.file(folder == null ? '/music/$name' : '$folder/$name')
      : Uri.parse('$scheme://provider/$name'),
  details: FileDetails(name: name),
  folder: folder,
  tags: tags,
);

void main() {
  test('audio tracks expose whether they are music videos', () {
    expect(track('song.mp3').isVideo, isFalse);
    expect(track('clip.mp4').isVideo, isTrue);
    expect(track('clip.mkv').isVideo, isTrue);
  });

  test('music folders include videos only when the setting is on', () async {
    final store = AudioStore();
    await store.addMusicFolder('/music');
    final audio = track('song.mp3');
    final video = track('clip.mp4');
    final library = AudioLibrary(
      store: store,
      library: LocalLibrary(),
      source: AudioLibrarySource.musicFolders,
      readTags: (path, {artwork = false}) async => ParsedAudio.empty,
      folderExists: (folder) async => true,
      listFolder: (folder) => Stream.fromIterable([audio, video]),
    );

    await library.reload();
    expect(library.tracks.map((item) => item.filename), [
      'song.mp3',
      'clip.mp4',
    ]);
    expect(
      library.albums
          .expand((group) => group.tracks)
          .map((item) => item.filename),
      isNot(contains('clip.mp4')),
    );

    await store.setIncludeMusicVideos(false);
    await library.reload();
    expect(library.tracks.map((item) => item.filename), ['song.mp3']);
  });

  test('MIDI is a song only where PORTA can play it', () async {
    final store = AudioStore();
    await store.addMusicFolder('/music');
    final library = AudioLibrary(
      store: store,
      library: LocalLibrary(),
      source: AudioLibrarySource.musicFolders,
      readTags: (path, {artwork = false}) async => ParsedAudio.empty,
      folderExists: (folder) async => true,
      listFolder: (folder) =>
          Stream.fromIterable([track('song.mp3'), track('tune.mid')]),
    );

    await library.reload();
    expect(library.tracks.map((item) => item.filename), [
      'song.mp3',
      'tune.mid',
    ]);

    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await library.reload();
    expect(library.tracks.map((item) => item.filename), ['song.mp3']);
    debugDefaultTargetPlatformOverride = null;
  });

  // Kotlin has no tests here: what Android indexes as audio must be audio.
  test('the device index and PORTA agree on what is audio', () {
    final index = File(
      'android/app/src/main/kotlin/com/brisk/porta/DeviceIndex.kt',
    ).readAsStringSync();
    final names = RegExp(r'val audio = setOf\(([^)]*)\)')
        .firstMatch(index)![1]!;
    final extensions = [
      for (final match in RegExp('"([^"]+)"').allMatches(names)) match[1]!,
    ];
    expect(extensions, containsAll(['mp3', 'amr', '3ga', 'mid', 'midi']));
    for (final extension in extensions) {
      expect(
        FileCategory.fromExtension(extension),
        FileCategory.audio,
        reason: extension,
      );
    }
  });

  test('music-folder exclusions omit only the selected subfolder', () async {
    final store = AudioStore();
    await store.addMusicFolder('/music');
    await store.excludeMusicFolder('/music/Voice notes');
    final library = AudioLibrary(
      store: store,
      library: LocalLibrary(),
      source: AudioLibrarySource.musicFolders,
      readTags: (path, {artwork = false}) async => ParsedAudio.empty,
      folderExists: (folder) async => true,
      listFolder: (folder) => Stream.fromIterable([
        track('song.mp3', folder: '/music/Albums'),
        track('memo.m4a', folder: '/music/Voice notes'),
        track('archive.mp3', folder: '/music archive'),
      ]),
    );

    await library.reload();

    expect(library.tracks.map((item) => item.filename), [
      'song.mp3',
      'archive.mp3',
    ]);
  });

  test(
    'a missing music root is reported while other roots still load',
    () async {
      final store = AudioStore();
      await store.addMusicFolder('/music');
      await store.addMusicFolder('/removed-drive');
      final library = AudioLibrary(
        store: store,
        library: LocalLibrary(),
        source: AudioLibrarySource.musicFolders,
        readTags: (path, {artwork = false}) async => ParsedAudio.empty,
        folderExists: (folder) async => folder != '/removed-drive',
        listFolder: (folder) => Stream.fromIterable([track('song.mp3')]),
      );

      await library.reload();

      expect(library.tracks.map((item) => item.filename), ['song.mp3']);
      expect(library.unavailableMusicFolders, ['/removed-drive']);
    },
  );

  test('lyrics index finds embedded and sibling .lrc lyrics', () async {
    final directory = await Directory.systemTemp.createTemp('porta-lyrics-');
    addTearDown(() => directory.delete(recursive: true));
    await File('${directory.path}/song.lrc').writeAsString('[00:01.00]Hello\n');

    final store = AudioStore();
    await store.addMusicFolder(directory.path);
    final song = track('song.mp3', folder: directory.path);
    final tagged = track(
      'tagged.mp3',
      folder: directory.path,
      tags: const AudioTags(lyrics: 'Embedded line'),
    );
    final plain = track('plain.mp3', folder: directory.path);
    final video = track('clip.mp4', folder: directory.path);
    final library = AudioLibrary(
      store: store,
      library: LocalLibrary(),
      source: AudioLibrarySource.musicFolders,
      readTags: (path, {artwork = false}) async => path.endsWith('tagged.mp3')
          ? const ParsedAudio(AudioTags(lyrics: 'Embedded line'))
          : ParsedAudio.empty,
      listFolder: (folder) => Stream.fromIterable([song, tagged, plain, video]),
    );

    await library.reload();
    await library.ensureLyricsFor(library.tracks);
    await settle();

    expect(library.hasLyrics(song), isTrue);
    expect(library.hasLyrics(tagged), isTrue);
    expect(library.hasLyrics(plain), isFalse);
    expect(library.hasLyrics(video), isFalse);
    expect(
      (await library.lyricsTracks()).map((item) => item.filename),
      containsAll(['song.mp3', 'tagged.mp3']),
    );
  });

  testWidgets('queue shows the current header, MV and lyrics badges', (
    tester,
  ) async {
    final store = AudioStore();
    final players = <FakePlayer>[];
    final services = AudioServices(
      store: store,
      controller: AudioController(
        store: store,
        open: (item) async => SelectedFile(
          details: item.details,
          access: TestFileAccess(Uint8List(0)),
          reference: item.reference,
        ),
        createPlayer: (file) {
          final player = FakePlayer(file);
          players.add(player);
          return player;
        },
      ),
    );
    await services.library(library: LocalLibrary()).reload();

    final song = track(
      'song.mp3',
      scheme: 'content',
      tags: const AudioTags(lyrics: 'Line'),
    );
    final video = track('clip.mp4', scheme: 'content');
    await tester.runAsync(() => services.controller.playTracks([song, video]));

    await tester.pumpWidget(
      AudioScope(
        services: services,
        child: const MaterialApp(home: QueueScreen()),
      ),
    );
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }

    expect(find.text('Queue'), findsOneWidget);
    expect(find.text('song'), findsWidgets);
    expect(find.bySemanticsLabel(RegExp('Now playing: song')), findsOneWidget);
    // The playing song is pinned on top and also highlighted in the list.
    expect(find.byType(LyricsBadge), findsWidgets);
    expect(find.byType(MusicVideoBadge), findsWidgets);
    expect(find.byTooltip('Shuffle queue'), findsOneWidget);
    expect(find.byTooltip('Queue options'), findsOneWidget);
  });
}
