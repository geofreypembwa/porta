import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../files/file_access.dart';
import '../files/file_details.dart';
import 'data/document_store.dart';
import 'document_services.dart';
import 'domain/document_item.dart';

/// Saves where someone is in a document and offers to resume there.
///
/// Viewers create one in `initState` and report each change of page, line,
/// sheet or slide. Saves are debounced, so scrolling never writes on every
/// frame, and the last position is written when the viewer closes. Files
/// without a stable reference, such as a one-off picker selection, are not
/// tracked.
class ReadingTracker {
  ReadingTracker._(this._store, this.reference, this._name, this._bytes);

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
  ReadingTracker.forStore(this._store, this.reference, this._name, this._bytes);

  final DocumentStore _store;
  final Uri reference;
  final String _name;
  final int? _bytes;
  Timer? _timer;
  ReadingPosition? _pending;
  bool _closed = false;

  static const saveDelay = Duration(milliseconds: 1500);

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
    _timer = Timer(saveDelay, flush);
  }

  /// Writes the pending position now.
  void flush() {
    _timer?.cancel();
    final pending = _pending;
    _pending = null;
    if (pending != null) {
      unawaited(
        _store.savePosition(reference, pending).catchError((Object _) {}),
      );
    }
  }

  void close() {
    flush();
    _closed = true;
  }

  /// Applies the Resume setting: jumps straight to the saved position, offers
  /// it in a message with a Resume action, or does nothing.
  void offerResume(
    BuildContext context,
    void Function(ReadingPosition position) resume,
  ) {
    final position = saved;
    if (position == null) return;
    switch (_store.resume) {
      case ResumeMode.beginning:
        return;
      case ResumeMode.automatic:
        resume(position);
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text('Resumed at ${position.label}.')),
        );
      case ResumeMode.ask:
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content: Text('Continue from ${position.label}?'),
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
