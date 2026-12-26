import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../shared/file_labels.dart';
import '../../../shared/picture_timeline.dart';
import '../../library/local_library.dart';
import '../../video/presentation/clip_cover.dart';
import '../data/gallery_store.dart';
import '../domain/gallery_item.dart';
import 'gallery_cover.dart';

/// Photos and clips, newest first, under day headings.
class GalleryTimeline extends StatefulWidget {
  const GalleryTimeline({
    super.key,
    required this.items,
    required this.library,
    required this.store,
    required this.selection,
    required this.onOpen,
    required this.onRefresh,
    this.header,
    this.now,
    this.reveal,
    this.storageKey,
    this.onShown,
  });

  /// In order, newest first.
  final List<GalleryItem> items;
  final LocalLibrary library;
  final GalleryStore store;
  final PictureSelection selection;
  final ValueChanged<GalleryItem> onOpen;
  final Future<void> Function() onRefresh;

  /// Shown above the first day.
  final Widget? header;
  final DateTime? now;

  /// See [PictureTimeline.reveal] and [PictureTimeline.storageKey].
  final PictureReveal? reveal;
  final String? storageKey;
  final void Function(GalleryItem first, GalleryItem last)? onShown;

  @override
  State<GalleryTimeline> createState() => _GalleryTimelineState();
}

class _GalleryTimelineState extends State<GalleryTimeline> {
  Object? _sectionsKey;
  List<GallerySection> _sections = const [];

  List<GallerySection> _sectionsNow() {
    final now = widget.now ?? DateTime.now();
    // Tiny pictures fill a month at a glance; days would break them up.
    final byMonth = widget.store.density == GalleryStore.densities - 1;
    final key = (widget.items, byMonth, now.year, now.month, now.day);
    if (key != _sectionsKey) {
      _sectionsKey = key;
      _sections = gallerySections(widget.items, now: now, byMonth: byMonth);
      final seen = <DateTime>{};
      _sharedMinutes = {
        for (final item in widget.items)
          if (item.date case final date?)
            if (!seen.add(_minute(date))) _minute(date),
      };
    }
    return _sections;
  }

  /// Minutes in which more than one picture was taken.
  Set<DateTime> _sharedMinutes = const {};

  static DateTime _minute(DateTime date) =>
      DateTime(date.year, date.month, date.day, date.hour, date.minute);

  /// Read aloud, so that no two pictures sound the same: the day and time,
  /// and the name where those are not enough.
  String _label(GalleryItem item) => [
    item.isClip ? 'Clip' : 'Photo',
    if (item.date case final date?) ...[
      '${date.day} ${monthNames[date.month - 1]} ${date.year}',
      '${date.hour.toString().padLeft(2, '0')}:'
          '${date.minute.toString().padLeft(2, '0')}',
      if (_sharedMinutes.contains(_minute(date))) item.file.details.name,
    ] else
      item.file.details.name,
    if (item.clip?.duration case final length?) clipTime(length),
    if (widget.library.isFavorite(item.file)) 'favorite',
  ].join(', ');

  /// Faded while selecting, and still there: taking it away would move the
  /// pictures from under the finger.
  Widget _header(Widget header) => ListenableBuilder(
    listenable: widget.selection,
    builder: (context, child) => IgnorePointer(
      ignoring: widget.selection.active,
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 120),
        opacity: widget.selection.active ? .4 : 1,
        child: child,
      ),
    ),
    child: header,
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.store, widget.library]),
    builder: (context, _) => PictureTimeline<GalleryItem>(
      sections: _sectionsNow(),
      referenceOf: (item) => item.reference,
      placeOf: (item) => monthTitle(item.date),
      density: widget.store.density,
      onDensity: (value) => unawaited(widget.store.setDensity(value)),
      selection: widget.selection,
      onRefresh: widget.onRefresh,
      reveal: widget.reveal,
      storageKey: widget.storageKey,
      onShown: widget.onShown,
      header: switch (widget.header) {
        final header? => _header(header),
        null => null,
      },
      cell: (item, size) => PictureCell(
        reference: item.reference,
        label: _label(item),
        size: size,
        cover: GalleryCover(item: item),
        selection: widget.selection,
        favorite: widget.library.isFavorite(item.file),
        badge: item.isClip ? ClipBadge(duration: item.clip!.duration) : null,
        onOpen: () => widget.onOpen(item),
      ),
    ),
  );
}
