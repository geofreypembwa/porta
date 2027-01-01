import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:porta/app/porta_theme.dart';
import 'package:porta/features/audio/audio_services.dart';
import 'package:porta/features/audio/data/audio_library.dart';
import 'package:porta/features/audio/data/audio_store.dart';
import 'package:porta/features/audio/domain/audio_track.dart';
import 'package:porta/features/audio/domain/tag_reader.dart';
import 'package:porta/features/audio/playback/audio_controller.dart';
import 'package:porta/features/audio/presentation/audio_search_screen.dart';
import 'package:porta/features/audio/presentation/now_playing_sheets.dart';
import 'package:porta/features/audio/presentation/collection_screens.dart';
import 'package:porta/features/audio/presentation/album_cover_actions.dart';
import 'package:porta/features/audio/presentation/duplicates_screen.dart';
import 'package:porta/features/audio/presentation/hidden_tracks_screen.dart';
import 'package:porta/features/files/file_access.dart';
import 'package:porta/features/files/file_details.dart';
import 'package:porta/features/library/local_library.dart';

import 'support/fake_audio.dart';
import 'support/test_file_access.dart';

/// The catalogue every test below browses. Two albums by Kora (one with two
/// discs), one by Mira, and two genres.
final _catalogue = <AudioTrack>[
  _track(
    'Sunrise.mp3',
    title: 'Sunrise',
    artist: 'Kora',
    album: 'Dawn',
    genre: 'Jazz',
    year: 2019,
    track: 1,
    disc: 1,
  ),
  _track(
    'Midday.mp3',
    title: 'Midday',
    artist: 'Kora',
    album: 'Dawn',
    genre: 'Jazz',
    year: 2019,
    track: 1,
    disc: 2,
  ),
  _track(
    'Dusk.mp3',
    title: 'Dusk',
    artist: 'Kora',
    album: 'Evening',
    genre: 'Jazz',
    year: 2021,
    track: 1,
  ),
  _track(
    'Harbor.mp3',
    title: 'Harbor Lights',
    artist: 'Mira',
    album: 'Tides',
    genre: 'Folk',
    year: 2020,
    track: 1,
  ),
];

AudioTrack _track(
  String name, {
  required String title,
  required String artist,
  required String album,
  required String genre,
  required int year,
  required int track,
  int? disc,
}) => AudioTrack(
  reference: Uri.file('/music/$name'),
  details: FileDetails(name: name),
  folder: '/music',
  duration: const Duration(minutes: 3),
  tags: AudioTags(
    title: title,
    artist: artist,
    album: album,
    genre: genre,
    year: year,
    track: track,
    disc: disc,
  ),
);

Future<AudioServices> _services({List<AudioTrack>? tracks}) async {
  final store = AudioStore();
  await store.addMusicFolder('/music');
  final audio = AudioServices(
    store: store,
    controller: AudioController(
      store: store,
      open: (track) async => SelectedFile(
        details: track.details,
        access: TestFileAccess(Uint8List(0)),
        reference: track.reference,
      ),
      createPlayer: FakePlayer.new,
    ),
  );
  final library = AudioLibrary(
    store: store,
    library: LocalLibrary(),
    source: AudioLibrarySource.musicFolders,
    readTags: (path, {artwork = false}) async => ParsedAudio.empty,
    folderExists: (folder) async => true,
    listFolder: (folder) => Stream.fromIterable(tracks ?? _catalogue),
    // No real files here, so no lyrics file beside any song.
    readLyrics: (path) async => null,
  );
  audio.useLibrary(library);
  await library.reload();
  return audio;
}

Future<void> _show(
  WidgetTester tester,
  AudioServices audio,
  Widget home,
) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    AudioScope(
      services: audio,
      child: MaterialApp(theme: portaTheme(Brightness.light), home: home),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  group('Album details', () {
    testWidgets('shows facts, disc headings and queues the album', (
      tester,
    ) async {
      final audio = await _services();
      final album = audio.loadedLibrary!.albums.firstWhere(
        (album) => album.title == 'Dawn',
      );
      await _show(tester, audio, AlbumScreen(albumKey: album.key));

      expect(find.text('Dawn').hitTestable(), findsWidgets);
      expect(find.text('Kora'), findsWidgets);
      expect(find.textContaining('2019 · 2 tracks'), findsOneWidget);
      expect(find.text('Disc 1'), findsOneWidget);
      expect(find.text('Disc 2'), findsOneWidget);
      expect(find.text('Sunrise'), findsOneWidget);
      expect(find.text('Midday'), findsOneWidget);

      await tester.tap(find.byTooltip('Add album to queue'));
      await tester.pump(const Duration(milliseconds: 1));
      await tester.pumpAndSettle();
      expect(audio.controller.queue.length, 2);
      expect(find.byTooltip('Add album to playlist'), findsOneWidget);
    });

    testWidgets('explains when the album left the library', (tester) async {
      final audio = await _services();
      await _show(tester, audio, const AlbumScreen(albumKey: 'gone'));

      expect(
        find.text('This album is no longer in your library.'),
        findsOneWidget,
      );
    });
  });

  group('Artist details', () {
    testWidgets('lists the artist\'s albums and tracks', (tester) async {
      final audio = await _services();
      await _show(tester, audio, const ArtistScreen(name: 'Kora'));

      expect(find.text('Kora').hitTestable(), findsWidgets);
      expect(find.text('Albums'), findsOneWidget);
      expect(find.text('Dawn'), findsWidgets);
      expect(find.text('Evening'), findsWidgets);
      expect(find.text('Sunrise'), findsOneWidget);
      expect(find.text('Harbor Lights'), findsNothing);
    });

    testWidgets('explains when no tracks remain', (tester) async {
      final audio = await _services();
      await _show(tester, audio, const ArtistScreen(name: 'Nobody'));

      expect(find.text('No tracks by this artist remain.'), findsOneWidget);
    });
  });

  group('Genre details', () {
    testWidgets('lists only the genre\'s tracks', (tester) async {
      final audio = await _services();
      await _show(tester, audio, const GenreScreen(name: 'Folk'));

      expect(find.text('Harbor Lights'), findsOneWidget);
      expect(find.text('Sunrise'), findsNothing);
    });

    testWidgets('explains when the genre is empty', (tester) async {
      final audio = await _services();
      await _show(tester, audio, const GenreScreen(name: 'Opera'));

      expect(find.text('No tracks have this genre any more.'), findsOneWidget);
    });
  });

  group('Audio search', () {
    Future<void> search(WidgetTester tester, String query) async {
      await tester.enterText(find.byType(TextField), query);
      // The query is debounced by 250 ms.
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
    }

    testWidgets('matches titles, artists and genres case-insensitively', (
      tester,
    ) async {
      final audio = await _services();
      await _show(tester, audio, const AudioSearchScreen());
      expect(find.text('Search your local audio.'), findsOneWidget);
      expect(find.textContaining('Nothing leaves your device'), findsOneWidget);

      await search(tester, 'harbor');
      expect(find.text('Harbor Lights'), findsWidgets);
      expect(find.text('Sunrise'), findsNothing);

      await search(tester, 'JAZZ');
      expect(find.text('Sunrise'), findsWidgets);
      expect(find.text('Harbor Lights'), findsNothing);

      await search(tester, 'mir');
      expect(find.text('Harbor Lights'), findsWidgets);
    });

    testWidgets('says so when nothing matches', (tester) async {
      final audio = await _services();
      await _show(tester, audio, const AudioSearchScreen());

      await search(tester, 'zzz');
      expect(find.text('No audio matches “zzz”.'), findsOneWidget);
    });

    testWidgets('clearing the query returns to the start prompt', (
      tester,
    ) async {
      final audio = await _services();
      await _show(tester, audio, const AudioSearchScreen());

      await search(tester, 'dusk');
      expect(find.text('Dusk'), findsWidgets);
      await tester.tap(find.byTooltip('Clear search'));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(find.text('Search your local audio.'), findsOneWidget);
      expect(find.textContaining('Nothing leaves your device'), findsOneWidget);
    });
  });

  group('Multi-selection', () {
    testWidgets('long-press selects, counts, selects all and cancels', (
      tester,
    ) async {
      final audio = await _services();
      final album = audio.loadedLibrary!.albums.firstWhere(
        (album) => album.title == 'Dawn',
      );
      await _show(tester, audio, AlbumScreen(albumKey: album.key));

      await tester.longPress(find.text('Sunrise'));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.tap(find.text('Select'));
      await tester.pumpAndSettle();
      expect(find.text('1 selected'), findsOneWidget);
      expect(find.byTooltip('Select all'), findsOneWidget);

      await tester.tap(find.byTooltip('Select all'));
      await tester.pumpAndSettle();
      expect(find.text('2 selected'), findsOneWidget);
      expect(find.byTooltip('Select none'), findsOneWidget);

      // System Back cancels the selection instead of leaving the screen.
      expect(await tester.binding.handlePopRoute(), isTrue);
      await tester.pumpAndSettle();
      expect(find.textContaining('selected'), findsNothing);
      expect(find.text('Sunrise'), findsOneWidget);
    });
  });

  group('Add to playlist', () {
    Future<AudioServices> openAlbum(WidgetTester tester) async {
      final audio = await _services();
      final album = audio.loadedLibrary!.albums.firstWhere(
        (album) => album.title == 'Dawn',
      );
      await _show(tester, audio, AlbumScreen(albumKey: album.key));
      return audio;
    }

    testWidgets('lists playlists and adds the tracks to the chosen one', (
      tester,
    ) async {
      final audio = await openAlbum(tester);
      await audio.store.createPlaylist('Road trip');

      await tester.tap(find.byTooltip('Add album to playlist'));
      await tester.pumpAndSettle();
      expect(find.text('Add 2 tracks to a playlist'), findsOneWidget);
      expect(find.text('New playlist'), findsOneWidget);
      expect(find.text('Road trip'), findsOneWidget);
      expect(find.text('0 tracks'), findsOneWidget);

      await tester.tap(find.text('Road trip'));
      await tester.pumpAndSettle();
      expect(find.text('Added to playlist.'), findsOneWidget);
      expect(audio.store.playlists.single.entries, hasLength(2));
    });

    testWidgets('creates a new playlist holding the tracks', (tester) async {
      final audio = await openAlbum(tester);

      await tester.tap(find.byTooltip('Add album to playlist'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('New playlist'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Evening mix');
      await tester.tap(find.text('Create'));
      await tester.pumpAndSettle();

      expect(find.text('Playlist created.'), findsOneWidget);
      final playlist = audio.store.playlists.single;
      expect(playlist.name, 'Evening mix');
      expect(playlist.entries, hasLength(2));
    });
  });

  group('Track information', () {
    testWidgets('shows present values and omits missing ones', (tester) async {
      final audio = await _services();
      final track = _catalogue.first;
      await _show(
        tester,
        audio,
        Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () => showTrackInfo(context, track),
                child: const Text('Info'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Info'));
      await tester.pumpAndSettle();
      expect(find.text('File information'), findsOneWidget);
      for (final value in [
        'Sunrise',
        'Sunrise.mp3',
        'Kora',
        'Dawn',
        'Jazz',
        '2019',
        '/music/Sunrise.mp3',
      ]) {
        expect(find.text(value), findsWidgets, reason: value);
      }
      // Composer is not tagged, so it is left out rather than invented.
      expect(find.text('Composer'), findsNothing);
      // Nothing is playing, so there are no technical stream values.
      expect(find.text('Codec'), findsNothing);
    });
  });

  group('Favorites', () {
    testWidgets('lists favorited tracks and explains when there are none', (
      tester,
    ) async {
      final audio = await _services();
      await _show(
        tester,
        audio,
        const CollectionScreen(collection: ListeningCollection.favorites),
      );
      expect(
        find.text('No audio favorites yet. Use a track’s menu to add one.'),
        findsOneWidget,
      );

      await audio.localLibrary!.toggleFavorite(_catalogue.last.libraryFile);
      await tester.pumpAndSettle();
      expect(find.text('Harbor Lights'), findsOneWidget);
      expect(find.text('Sunrise'), findsNothing);
    });
  });

  group('Never played', () {
    testWidgets('lists only tracks with no counted play', (tester) async {
      final audio = await _services();
      audio.store.countPlay(_catalogue.first.reference);
      await _show(
        tester,
        audio,
        const CollectionScreen(collection: ListeningCollection.neverPlayed),
      );

      expect(find.text('Sunrise'), findsNothing);
      expect(find.text('Midday'), findsOneWidget);
      expect(find.text('Dusk'), findsOneWidget);
      expect(find.text('Harbor Lights'), findsOneWidget);
      expect(
        find.textContaining('not listened to yet'),
        findsOneWidget,
        reason: 'the description says what the list means',
      );
    });

    testWidgets('says so when every track has been played', (tester) async {
      final audio = await _services();
      for (final track in _catalogue) {
        audio.store.countPlay(track.reference);
      }
      await _show(
        tester,
        audio,
        const CollectionScreen(collection: ListeningCollection.neverPlayed),
      );

      expect(find.text('Every track has been played.'), findsOneWidget);
    });

    testWidgets('does not claim everything was played when there is no audio', (
      tester,
    ) async {
      final audio = await _services(tracks: const []);
      await _show(
        tester,
        audio,
        const CollectionScreen(collection: ListeningCollection.neverPlayed),
      );

      expect(find.text('No audio found yet.'), findsOneWidget);
      expect(find.text('Every track has been played.'), findsNothing);
    });

    test('is offered with the other listening collections', () {
      expect(
        ListeningCollection.values.map((collection) => collection.label),
        contains('Never played'),
      );
    });
  });

  group('Possible duplicates', () {
    final copies = [
      ..._catalogue,
      AudioTrack(
        reference: Uri.file('/backup/Sunrise copy.mp3'),
        details: const FileDetails(name: 'Sunrise copy.mp3'),
        folder: '/backup',
        duration: const Duration(minutes: 3),
        tags: const AudioTags(title: 'sunrise', artist: 'KORA', album: 'Dawn'),
      ),
    ];

    testWidgets('groups copies and shows where each one lives', (tester) async {
      final audio = await _services(tracks: copies);
      await _show(tester, audio, const DuplicatesScreen());

      expect(find.text('1 duplicate group'), findsOneWidget);
      expect(find.text('Sunrise · Kora'), findsOneWidget);
      expect(find.text('2 copies'), findsOneWidget);
      expect(find.text('Sunrise.mp3'), findsOneWidget);
      expect(find.text('Sunrise copy.mp3'), findsOneWidget);
      expect(find.textContaining('/backup'), findsOneWidget);
      expect(find.textContaining('/music'), findsOneWidget);
      // Only the duplicated recording is listed.
      expect(find.text('Harbor.mp3'), findsNothing);
      expect(find.textContaining('Nothing is changed'), findsOneWidget);
    });

    testWidgets('a copy opens the usual track menu', (tester) async {
      final audio = await _services(tracks: copies);
      await _show(tester, audio, const DuplicatesScreen());

      await tester.tap(find.byTooltip('More options for Sunrise copy.mp3'));
      await tester.pumpAndSettle();
      expect(find.text('Add to queue'), findsOneWidget);
    });

    testWidgets('says so when there are none', (tester) async {
      final audio = await _services();
      await _show(tester, audio, const DuplicatesScreen());

      expect(find.text('No duplicates found.'), findsOneWidget);
    });
  });

  group('Hide from library', () {
    testWidgets('hides a track from its menu and Undo brings it back', (
      tester,
    ) async {
      final audio = await _services();
      final album = audio.loadedLibrary!.albums.firstWhere(
        (album) => album.title == 'Dawn',
      );
      await _show(tester, audio, AlbumScreen(albumKey: album.key));
      expect(find.text('Sunrise'), findsOneWidget);

      await tester.tap(find.byTooltip('More options for Sunrise'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Hide from library'),
        100,
        scrollable: find.descendant(
          of: find.byType(BottomSheet),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.ensureVisible(find.text('Hide from library'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Hide from library'));
      await tester.pumpAndSettle();

      expect(find.text('Hidden from your library.'), findsOneWidget);
      expect(find.text('Sunrise'), findsNothing);
      expect(find.text('Midday'), findsOneWidget);
      expect(audio.store.isHidden(_catalogue.first.reference), isTrue);

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(audio.store.isHidden(_catalogue.first.reference), isFalse);
      expect(find.text('Sunrise'), findsOneWidget);
    });

    testWidgets('the Hidden tracks screen lists and unhides tracks', (
      tester,
    ) async {
      final audio = await _services();
      await audio.store.hideTrack(_catalogue.last.libraryFile);
      await audio.loadedLibrary!.reload();
      await _show(tester, audio, const HiddenTracksScreen());

      expect(find.text('Harbor.mp3'), findsOneWidget);
      expect(find.textContaining('1 hidden track'), findsOneWidget);
      expect(
        audio.loadedLibrary!.tracks.map((track) => track.filename),
        isNot(contains('Harbor.mp3')),
      );

      ScaffoldMessenger.of(tester.element(find.text('Unhide'))).showSnackBar(
        const SnackBar(content: Text('Hidden from your library.')),
      );
      await tester.pump();
      expect(find.text('Hidden from your library.'), findsOneWidget);

      await tester.tap(find.text('Unhide'));
      await tester.pumpAndSettle();
      expect(find.text('Hidden from your library.'), findsNothing);
      expect(find.text('No hidden tracks.'), findsOneWidget);
      expect(
        audio.loadedLibrary!.tracks.map((track) => track.filename),
        contains('Harbor.mp3'),
      );
    });

    testWidgets('Unhide all asks first, then restores every track', (
      tester,
    ) async {
      final audio = await _services();
      for (final track in _catalogue.take(2)) {
        await audio.store.hideTrack(track.libraryFile);
      }
      await _show(tester, audio, const HiddenTracksScreen());

      await tester.tap(find.text('Unhide all'));
      await tester.pumpAndSettle();
      expect(find.text('Unhide all tracks?'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Unhide all'));
      await tester.pumpAndSettle();

      expect(audio.store.hiddenTracks, isEmpty);
      expect(find.text('No hidden tracks.'), findsOneWidget);
    });
  });

  group('Album cover', () {
    SelectedFile image(List<int> bytes, {bool released = false}) =>
        SelectedFile(
          details: const FileDetails(name: 'front.png'),
          access: TestFileAccess(Uint8List.fromList(bytes)),
        );

    Widget chooser(
      String key,
      Future<SelectedFile?> Function() pick, {
      Future<bool> Function(Uint8List)? decodes,
    }) => Scaffold(
      body: Builder(
        builder: (context) => TextButton(
          onPressed: () => chooseAlbumCover(
            context,
            key,
            pickFile: pick,
            decodes: decodes ?? (_) async => true,
          ),
          child: const Text('Choose'),
        ),
      ),
    );

    testWidgets('a chosen image becomes the album cover', (tester) async {
      final audio = await _services();
      final key = audio.loadedLibrary!.albums.first.key;
      await _show(tester, audio, chooser(key, () async => image([1, 2, 3, 4])));

      await tester.tap(find.text('Choose'));
      await tester.pumpAndSettle();

      expect(audio.store.hasAlbumCover(key), isTrue);
      expect(
        await audio.store.albumCover(key),
        Uint8List.fromList([1, 2, 3, 4]),
      );
      expect(find.textContaining('Your files are not changed'), findsOneWidget);
    });

    testWidgets('a file that is not an image is refused', (tester) async {
      final audio = await _services();
      final key = audio.loadedLibrary!.albums.first.key;
      await _show(
        tester,
        audio,
        chooser(key, () async => image([9, 9, 9]), decodes: (_) async => false),
      );

      await tester.tap(find.text('Choose'));
      await tester.pumpAndSettle();

      expect(audio.store.hasAlbumCover(key), isFalse);
      expect(find.textContaining('not an image'), findsOneWidget);
    });

    testWidgets('cancelling the picker changes nothing', (tester) async {
      final audio = await _services();
      final key = audio.loadedLibrary!.albums.first.key;
      await _show(tester, audio, chooser(key, () async => null));

      await tester.tap(find.text('Choose'));
      await tester.pumpAndSettle();

      expect(audio.store.hasAlbumCover(key), isFalse);
    });

    testWidgets('the album screen offers Choose and then Reset', (
      tester,
    ) async {
      final audio = await _services();
      final album = audio.loadedLibrary!.albums.firstWhere(
        (album) => album.title == 'Dawn',
      );
      await _show(tester, audio, AlbumScreen(albumKey: album.key));

      await tester.tap(find.byTooltip('More options').first);
      await tester.pumpAndSettle();
      expect(find.text('Choose cover image'), findsOneWidget);
      expect(find.text('Use cover from audio files'), findsNothing);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();

      await audio.store.setAlbumCover(album.key, Uint8List.fromList([1, 2]));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('More options').first);
      await tester.pumpAndSettle();
      expect(find.text('Use cover from audio files'), findsOneWidget);

      await tester.tap(find.text('Use cover from audio files'));
      await tester.pumpAndSettle();
      expect(audio.store.hasAlbumCover(album.key), isFalse);
    });

    testWidgets('the album artwork draws the chosen image', (tester) async {
      final audio = await _services();
      final album = audio.loadedLibrary!.albums.firstWhere(
        (album) => album.title == 'Dawn',
      );
      final chosen = Uint8List.fromList([5, 6, 7, 8]);
      await audio.store.setAlbumCover(album.key, chosen);
      await _show(tester, audio, AlbumScreen(albumKey: album.key));

      final images = tester
          .widgetList<Image>(find.byType(Image))
          .map((image) => image.image)
          .whereType<ResizeImage>()
          .map((image) => image.imageProvider)
          .whereType<MemoryImage>();
      expect(images.map((image) => image.bytes), contains(chosen));
    });
  });
}
