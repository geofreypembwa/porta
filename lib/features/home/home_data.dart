import 'package:flutter/foundation.dart';

import '../audio/audio_services.dart';
import '../device_library/device_library.dart';
import '../documents/document_services.dart';
import '../files/file_details.dart';
import '../images/image_services.dart';
import '../library/library_view.dart';
import '../library/local_library.dart';
import '../video/video_services.dart';

/// What a Continue card resumes.
enum ContinueKind {
  listening('Listening'),
  watching('Watching'),
  reading('Reading');

  const ContinueKind(this.label);
  final String label;
}

/// One thing the person stopped part-way through. Every field comes from a
/// saved position; nothing is invented.
class ContinueEntry {
  const ContinueEntry({
    required this.kind,
    required this.file,
    required this.title,
    required this.detail,
    this.progress,
    this.updated,
  });

  final ContinueKind kind;
  final LibraryFile file;
  final String title;
  final String detail;

  /// 0 to 1 when the total length is known.
  final double? progress;
  final DateTime? updated;
}

String clockLabel(Duration value) {
  final total = value.inSeconds;
  final hours = total ~/ 3600;
  final minutes = (total % 3600) ~/ 60;
  final seconds = total % 60;
  String two(int n) => n.toString().padLeft(2, '0');
  return hours > 0
      ? '$hours:${two(minutes)}:${two(seconds)}'
      : '$minutes:${two(seconds)}';
}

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

  /// Positions to resume, newest first.
  List<ContinueEntry> continueEntries({int limit = 12}) {
    final entries = <ContinueEntry>[];

    // Listening: long recordings keep a position.
    final audioLibrary = audio.loadedLibrary;
    final audioStore = audio.store;
    // The queue that is paused, or back from last time.
    final controller = audio.controller;
    final queued = controller.playing || controller.private
        ? null
        : controller.track;
    if (queued != null && audioStore.rememberQueue) {
      final total = queued.duration;
      entries.add(
        ContinueEntry(
          kind: ContinueKind.listening,
          file: queued.libraryFile,
          title: queued.title,
          detail: '${controller.queue.index + 1} of ${controller.queue.length}',
          progress: total == null || total.inMilliseconds <= 0
              ? null
              : (controller.state.position.inMilliseconds /
                        total.inMilliseconds)
                    .clamp(0.0, 1.0),
          updated: DateTime.now(),
        ),
      );
    }
    for (final MapEntry(key: reference, value: position)
        in audioStore.positions.entries) {
      if (audio.bin.isAway(reference) || reference == queued?.reference) {
        continue;
      }
      final track = audioLibrary?.track(reference);
      final name = track?.filename ?? _nameOf(reference, 'Recording');
      final total = track?.duration;
      entries.add(
        ContinueEntry(
          kind: ContinueKind.listening,
          file:
              track?.libraryFile ??
              LibraryFile(reference, FileDetails(name: name)),
          title: track?.title ?? _stem(name),
          detail: total == null
              ? 'At ${clockLabel(position)}'
              : '${clockLabel(position)} of ${clockLabel(total)}',
          progress: total == null || total.inMilliseconds <= 0
              ? null
              : (position.inMilliseconds / total.inMilliseconds).clamp(
                  0.0,
                  1.0,
                ),
          updated: audioStore.positionSavedAt(reference),
        ),
      );
    }

    // Watching.
    final videoLibrary = video.loadedLibrary;
    for (final MapEntry(key: reference, value: saved)
        in video.store.positions.entries) {
      if (saved.progress >= .97) continue;
      final item = videoLibrary?.item(reference);
      final name = item?.filename ?? _nameOf(reference, 'Video');
      entries.add(
        ContinueEntry(
          kind: ContinueKind.watching,
          file:
              item?.libraryFile ??
              LibraryFile(reference, FileDetails(name: name)),
          title: item?.title ?? _stem(name),
          detail:
              '${clockLabel(saved.position)} of ${clockLabel(saved.duration)}',
          progress: saved.progress,
          updated: saved.savedAt,
        ),
      );
    }

    // Reading.
    final documentLibrary = documents.loadedLibrary;
    for (final (reference, position) in documents.store.continueReading) {
      final item = documentLibrary?.item(reference);
      final name =
          item?.name ?? position.name ?? _nameOf(reference, 'Document');
      final total = position.total;
      entries.add(
        ContinueEntry(
          kind: ContinueKind.reading,
          file:
              item?.file ??
              LibraryFile(
                reference,
                FileDetails(name: name, byteLength: position.byteLength),
              ),
          title: name,
          detail: position.label,
          progress: total == null || total <= 1
              ? null
              : ((position.index + 1) / total).clamp(0.0, 1.0),
          updated: position.updated,
        ),
      );
    }

    // Entries without a time (positions saved by older versions) go last.
    entries.sort((a, b) {
      final left = a.updated?.millisecondsSinceEpoch ?? 0;
      final right = b.updated?.millisecondsSinceEpoch ?? 0;
      return right.compareTo(left);
    });
    return entries.take(limit).toList();
  }

  static String _nameOf(Uri reference, String fallback) {
    final segments = reference.pathSegments.where((s) => s.isNotEmpty);
    return segments.isEmpty ? fallback : Uri.decodeComponent(segments.last);
  }

  static String _stem(String name) {
    final dot = name.lastIndexOf('.');
    return dot > 0 ? name.substring(0, dot) : name;
  }
}
