import 'package:flutter/foundation.dart';

import '../audio/audio_services.dart';
import '../documents/document_services.dart';
import '../files/file_details.dart';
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
    this.queue = false,
  });

  final ContinueKind kind;
  final LibraryFile file;
  final String title;
  final String detail;

  /// 0 to 1 when the total length is known.
  final double? progress;
  final DateTime? updated;

  /// The paused music queue, rather than one file's saved position.
  final bool queue;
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

/// Cards removed but still within reach of Undo. Nothing is forgotten until
/// the Undo message closes, so putting one back changes nothing at all.
class ContinueRemovals extends ChangeNotifier {
  static final instance = ContinueRemovals();

  final _hidden = <(ContinueKind, Uri)>{};

  bool hides(ContinueEntry entry) =>
      _hidden.contains((entry.kind, entry.file.reference));

  void hide(Iterable<ContinueEntry> entries) {
    _hidden.addAll([for (final e in entries) (e.kind, e.file.reference)]);
    notifyListeners();
  }

  void show(Iterable<ContinueEntry> entries) {
    _hidden.removeAll([for (final e in entries) (e.kind, e.file.reference)]);
    notifyListeners();
  }
}

/// The one place every Continue card comes from: saved positions and the
/// paused queue.
class ContinueSource {
  const ContinueSource({this.audio, this.video, this.documents});

  /// Each is null where a screen only deals with its own kind.
  final AudioServices? audio;
  final VideoServices? video;
  final DocumentServices? documents;

  Listenable get listenable => Listenable.merge([
    ContinueRemovals.instance,
    ?audio?.store,
    ?audio?.controller.current,
    ?video?.store,
    ?documents?.store,
    ?audio?.loadedLibrary,
    ?video?.loadedLibrary,
    ?documents?.loadedLibrary,
  ]);

  /// Whether the person wants this kind among Home's Continue cards.
  bool showsOnHome(ContinueKind kind) => switch (kind) {
    ContinueKind.listening => audio?.store.continueHome ?? true,
    ContinueKind.watching => video?.store.settings.continueHome ?? true,
    ContinueKind.reading => documents?.store.continueHome ?? true,
  };

  /// What can be continued, newest first; of one [kind] when given.
  List<ContinueEntry> entries({ContinueKind? kind, int? limit}) {
    final entries = <ContinueEntry>[];

    final audio = this.audio;
    final video = this.video;
    final documents = this.documents;
    if (audio != null) {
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
            detail:
                '${controller.queue.index + 1} of ${controller.queue.length}',
            progress: total == null || total.inMilliseconds <= 0
                ? null
                : (controller.state.position.inMilliseconds /
                          total.inMilliseconds)
                      .clamp(0.0, 1.0),
            updated: DateTime.now(),
            queue: true,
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
    }

    // Watching. With places no longer kept, the older ones are not offered;
    // they come back if the setting does.
    if (video != null && video.store.settings.savePositions) {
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
    }

    if (documents != null) {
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
    }

    // Entries without a time (positions saved by older versions) go last.
    entries.sort((a, b) {
      final left = a.updated?.millisecondsSinceEpoch ?? 0;
      final right = b.updated?.millisecondsSinceEpoch ?? 0;
      return right.compareTo(left);
    });
    final shown = entries.where(
      (entry) =>
          (kind == null || entry.kind == kind) &&
          !ContinueRemovals.instance.hides(entry),
    );
    return (limit == null ? shown : shown.take(limit)).toList();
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
