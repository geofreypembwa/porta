import 'package:flutter/foundation.dart';

import '../audio/audio_services.dart';
import '../continue/continue_entries.dart';
import '../device_library/device_library.dart';
import '../documents/document_services.dart';
import '../images/image_services.dart';
import '../library/library_view.dart';
import '../library/local_library.dart';
import '../video/video_services.dart';

export '../continue/continue_entries.dart';

/// Reads PORTA's stores for Home: real library counts and resume cards.
class HomeData {
  HomeData({
    required this.library,
    required this.audio,
    required this.video,
    required this.documents,
    required this.images,
    this.device,
  });

  final LocalLibrary library;
  final AudioServices audio;
  final VideoServices video;
  final DocumentServices documents;
  final ImageServices images;
  final DeviceLibrary? device;

  /// Everything Home shows changes through one of these.
  Listenable get listenable => Listenable.merge([
    library,
    audio.store,
    video.store,
    documents.store,
    images.store,
    audio.controller.current,
    ContinueRemovals.instance,
    ?audio.loadedLibrary,
    ?video.loadedLibrary,
    ?documents.loadedLibrary,
    ?images.loadedLibrary,
    ?device,
  ]);

  /// How many files PORTA has found in [category], or null when it does not
  /// know yet. A count is shown only when it is real.
  int? count(LibraryCategory category) {
    final indexed = device;
    if (indexed != null &&
        indexed.access == DeviceAccess.granted &&
        indexed.counts.isNotEmpty &&
        !indexed.running) {
      return indexed.counts[category.name] ?? 0;
    }
    return switch (category) {
      LibraryCategory.images => _loaded(
        images.loadedLibrary?.items.length,
        images.loadedLibrary?.loaded,
      ),
      LibraryCategory.videos => _loaded(
        video.loadedLibrary?.items.length,
        video.loadedLibrary?.loaded,
      ),
      LibraryCategory.audio => _loaded(
        audio.loadedLibrary?.tracks.length,
        audio.loadedLibrary?.loaded,
      ),
      LibraryCategory.documents => _loaded(
        documents.loadedLibrary?.items.length,
        documents.loadedLibrary?.loaded,
      ),
    };
  }

  static int? _loaded(int? count, bool? loaded) =>
      loaded == true ? count : null;

  /// Libraries that need loading before [count] is known.
  Future<void> loadCounts() async {
    if (device?.access == DeviceAccess.granted) return;
    await Future.wait([
      ?images.loadedLibrary?.ensureLoaded(),
      ?video.loadedLibrary?.ensureLoaded(),
      ?audio.loadedLibrary?.ensureLoaded(),
      ?documents.loadedLibrary?.ensureLoaded(),
    ]);
  }

  ContinueSource get continuing =>
      ContinueSource(audio: audio, video: video, documents: documents);

  /// Positions to resume, newest first.
  List<ContinueEntry> continueEntries({int limit = 12}) {
    final source = continuing;
    return [
      for (final entry in source.entries())
        if (source.showsOnHome(entry.kind)) entry,
    ].take(limit).toList();
  }
}
