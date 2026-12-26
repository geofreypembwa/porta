import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../files/file_access.dart';
import '../files/file_details.dart';
import 'data/document_store.dart';
import 'document_services.dart';
import 'domain/document_item.dart';
import '../../shared/messages.dart';

/// Saves where someone is in a document and offers to resume there.
///
/// Viewers create one in `initState` and report each change of page, line,
/// sheet or slide. Skimming is not reading: a place is written only after
/// the reader has stayed on it for [dwell], and closing the viewer does not
/// force a place that was not held that long. A saved place therefore
/// survives a skim past it, and scrolling never writes on every frame. In
/// the same way a document is added to Recently opened only once it has
/// stayed open for [dwell]. Files without a stable reference, such as a
/// one-off picker selection, are not tracked.
class ReadingTracker {
  ReadingTracker._(this._store, this.reference, this._name, this._bytes)
    : dwell = defaultDwell,
      _resumeNow = _takeRequest(reference) {
    _openedTimer = Timer(dwell, _recordOpened);
  }

  /// A tracker for [file], or null when Documents is unavailable or the file
  /// has no stable reference.
  static ReadingTracker? of(BuildContext context, SelectedFile file) =>
      ofReference(context, file.reference, file.details);

  /// A tracker for [reference] and [details], used when the caller no longer
  /// holds the [SelectedFile] handle (such as in-memory Office packages).
  static ReadingTracker? ofReference(
    BuildContext context,
    Uri? reference,
    FileDetails details,
  ) {
    final services = DocumentScope.read(context);
    if (reference == null || services == null) return null;
    return ReadingTracker._(
      services.store,
      reference,
      details.name,
      details.byteLength,
    );
  }

  /// For tests.
  @visibleForTesting
  ReadingTracker.forStore(
    this._store,
    this.reference,
    this._name,
    this._bytes, {
    this.dwell = defaultDwell,
  }) : _resumeNow = _takeRequest(reference) {
    _openedTimer = Timer(dwell, _recordOpened);
  }

  static Uri? _requested;

  /// A Continue card asks the next viewer to go straight to the saved place.
  /// The request is for one opening: any viewer that opens ends it, so it
  /// cannot wait around for a file opened from a list later.
  static void resumeNext(Uri reference) => _requested = reference;

  static bool _takeRequest(Uri reference) {
    final requested = _requested == reference;
    _requested = null;
    return requested;
  }

  final bool _resumeNow;
  final DocumentStore _store;
  final Uri reference;
  final String _name;
  final int? _bytes;
  Timer? _timer;
  Timer? _openedTimer;
  ReadingPosition? _pending;
  bool _closed = false;

  /// How long a place, or the document itself, must be held before it counts
  /// as reading and not scanning.
  static const defaultDwell = Duration(seconds: 8);

  /// How long this tracker waits; shorter in tests.
  final Duration dwell;

  DocumentStore get store => _store;

  /// The saved position worth resuming, if any.
  ReadingPosition? get saved {
    final position = _store.position(reference);
    return position != null && position.meaningful ? position : null;
  }

  void update(PositionUnit unit, int index, {int? total, String? detail}) {
    if (_closed) return;
    _pending = ReadingPosition(
      unit: unit,
      index: index,
      total: total,
      detail: detail,
      updated: DateTime.now(),
      name: _name,
      byteLength: _bytes,
    );
    _timer?.cancel();
    _timer = Timer(dwell, _commit);
  }

  /// The reader stayed on the pending place long enough: write it.
  void _commit() {
    final pending = _pending;
    _pending = null;
    if (pending != null) {
      unawaited(
        _store.savePosition(reference, pending).catchError((Object _) {}),
      );
    }
  }

  void _recordOpened() {
    if (_closed) return;
    unawaited(
      _store
          .recordOpened(reference, _name, byteLength: _bytes)
          .catchError((Object _) {}),
    );
  }

  /// Stops tracking. A place that was not held for [dwell] is dropped, not
  /// saved, so a skim never replaces where the reader really stopped.
  void close() {
    _closed = true;
    _timer?.cancel();
    _openedTimer?.cancel();
    _pending = null;
  }

  /// Applies the Resume setting: jumps straight to the saved position, offers
  /// it in a message with a Resume action, or does nothing. A file opened from
  /// a Continue card always jumps, and offers to start over instead.
  void offerResume(
    BuildContext context,
    void Function(ReadingPosition position) resume,
  ) {
    final position = saved;
    if (position == null) return;
    if (_resumeNow) {
      resume(position);
      ScaffoldMessenger.maybeOf(context)
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(_resumedMessage(position)),
            persist: false,
            duration: const Duration(seconds: 8),
            action: SnackBarAction(
              label: 'Start over',
              onPressed: () => resume(
                ReadingPosition(
                  unit: position.unit,
                  index: 0,
                  total: position.total,
                  updated: DateTime.now(),
                ),
              ),
            ),
          ),
        );
      return;
    }
    switch (_store.resume) {
      case ResumeMode.beginning:
        return;
      case ResumeMode.automatic:
        resume(position);
        showMessage(context, _resumedMessage(position));
      case ResumeMode.ask:
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content: Text('Continue from ${position.label}?'),
            persist: false,
            duration: const Duration(seconds: 8),
            action: SnackBarAction(
              label: 'Resume',
              onPressed: () => resume(position),
            ),
          ),
        );
    }
  }
}

/// The place reads as part of the sentence: "Resumed at page 4 of 9."
String _resumedMessage(ReadingPosition position) {
  final label = position.label;
  return 'Resumed at ${label[0].toLowerCase()}${label.substring(1)}.';
}
