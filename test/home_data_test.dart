import 'package:flutter_test/flutter_test.dart';
import 'package:porta/features/audio/audio_services.dart';
import 'package:porta/features/documents/document_services.dart';
import 'package:porta/features/documents/domain/document_item.dart';
import 'package:porta/features/home/home_data.dart';
import 'package:porta/features/images/image_services.dart';
import 'package:porta/features/library/library_view.dart';
import 'package:porta/features/library/local_library.dart';
import 'package:porta/features/video/video_services.dart';

HomeData data(
  LocalLibrary library,
  AudioServices audio,
  VideoServices video,
  DocumentServices documents,
) {
  return HomeData(
    library: library,
    audio: audio,
    video: video,
    documents: documents,
    images: ImageServices.inMemory(),
  );
}

void main() {
  test('Continue shows only real saved progress, newest first', () async {
    final library = LocalLibrary();
    final audio = AudioServices.inMemory();
    final video = VideoServices.inMemory();
    final documents = DocumentServices.inMemory();
    addTearDown(() {
      library.dispose();
      video.dispose();
      documents.dispose();
    });
    final home = data(library, audio, video, documents);
    expect(home.continueEntries(), isEmpty, reason: 'nothing is invented');

    await audio.store.savePosition(
      Uri.file('/books/Long Talk.mp3'),
      const Duration(minutes: 12, seconds: 5),
    );
    await video.store.savePosition(
      Uri.file('/movies/Trip.mp4'),
      const Duration(minutes: 20),
      const Duration(minutes: 80),
    );
    await documents.store.savePosition(
      Uri.file('/docs/Report.pdf'),
      ReadingPosition(
        unit: PositionUnit.page,
        index: 6,
        total: 12,
        updated: DateTime.now().add(const Duration(minutes: 1)),
        name: 'Report.pdf',
      ),
    );

    await video.store.updateSettings({'continueHome': false});
    expect(home.continueEntries(), hasLength(2), reason: 'Home hides it too');
    await video.store.updateSettings({'continueHome': true});

    final entries = home.continueEntries();
    expect(entries.map((e) => e.kind).toSet(), {
      ContinueKind.listening,
      ContinueKind.watching,
      ContinueKind.reading,
    });
    expect(entries.first.kind, ContinueKind.reading);
    expect(entries.first.title, 'Report.pdf');
    expect(entries.first.progress, closeTo(7 / 12, .001));
    final movie = entries.singleWhere((e) => e.kind == ContinueKind.watching);
    expect(movie.title, 'Trip');
    expect(movie.detail, '20:00 of 1:20:00');
    expect(movie.progress, closeTo(.25, .001));
    final talk = entries.singleWhere((e) => e.kind == ContinueKind.listening);
    expect(talk.detail, 'At 12:05');
    expect(talk.progress, isNull);
  });

  test('finished videos leave Continue', () async {
    final library = LocalLibrary();
    final audio = AudioServices.inMemory();
    final video = VideoServices.inMemory();
    final documents = DocumentServices.inMemory();
    addTearDown(() {
      library.dispose();
      video.dispose();
      documents.dispose();
    });
    await video.store.savePosition(
      Uri.file('/movies/Almost.mp4'),
      const Duration(minutes: 59, seconds: 55),
      const Duration(minutes: 60),
    );
    expect(data(library, audio, video, documents).continueEntries(), isEmpty);
  });

  test('counts are unknown, never zero, before a library has loaded', () {
    final library = LocalLibrary();
    final audio = AudioServices.inMemory();
    final video = VideoServices.inMemory();
    final documents = DocumentServices.inMemory();
    addTearDown(() {
      library.dispose();
      video.dispose();
      documents.dispose();
    });
    final home = data(library, audio, video, documents);
    for (final category in LibraryCategory.values) {
      expect(home.count(category), isNull, reason: category.name);
    }
  });

  test('clock labels', () {
    expect(clockLabel(const Duration(seconds: 7)), '0:07');
    expect(clockLabel(const Duration(minutes: 3, seconds: 9)), '3:09');
    expect(
      clockLabel(const Duration(hours: 1, minutes: 2, seconds: 3)),
      '1:02:03',
    );
  });
}
