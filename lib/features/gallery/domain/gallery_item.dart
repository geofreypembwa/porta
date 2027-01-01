import '../../../shared/file_labels.dart';
import '../../../shared/picture_timeline.dart' show PictureSection;
import '../../images/domain/image_item.dart';
import '../../images/formats/detect.dart';
import '../../images/exif_info.dart' show dateFromName;
import '../../library/local_library.dart';
import '../../video/domain/video_item.dart';

export '../../media/camera_folder.dart';

/// One photo or clip. Gallery owns no files: this only points at what Images
/// and Videos already know, so a favorite or a delete is the same everywhere.
class GalleryItem {
  GalleryItem.photo(ImageItem this.photo)
    : clip = null,
      file = photo.file,
      folder = photo.folder,
      date = photo.date;

  GalleryItem.clip(VideoItem this.clip)
    : photo = null,
      file = clip.libraryFile,
      folder = clip.folder,
      date = dateFromName(clip.filename) ?? clip.modified;

  final ImageItem? photo;
  final VideoItem? clip;
  final LibraryFile file;
  final String? folder;
  final DateTime? date;

  Uri get reference => file.reference;
  bool get isClip => clip != null;
}

/// Whether [folder] is [parent] or lies below it.
bool isInFolder(String folder, String parent) =>
    folder == parent ||
    folder.startsWith('$parent/') ||
    folder.startsWith('$parent\\');

/// A camera set to keep RAW files writes each shot twice. The RAW is left out
/// where a photo of the same name lies beside it, unless it is in [keep].
List<GalleryItem> withoutRawTwins(
  List<GalleryItem> items, {
  Set<Uri> keep = const {},
}) {
  bool isRaw(GalleryItem item) => rawExtensions.contains(item.photo?.extension);
  String shot(GalleryItem item) {
    final name = item.file.details.name.toLowerCase();
    // Pixel phones write PXL_1.RAW-01.COVER.jpg and PXL_1.RAW-02.ORIGINAL.dng.
    var end = name.indexOf('.raw-');
    if (end < 0) end = name.lastIndexOf('.');
    return '${item.folder}/${end < 0 ? name : name.substring(0, end)}';
  }

  final developed = {
    for (final item in items)
      if (item.photo != null && item.folder != null && !isRaw(item)) shot(item),
  };
  return [
    for (final item in items)
      if (!isRaw(item) ||
          keep.contains(item.reference) ||
          !developed.contains(shot(item)))
        item,
  ];
}

/// Newest first. What has no date comes last.
List<GalleryItem> newestFirst(Iterable<GalleryItem> items) =>
    items.toList()..sort((a, b) {
      final order = switch ((a.date, b.date)) {
        (null, null) => 0,
        (null, _) => 1,
        (_, null) => -1,
        (final x?, final y?) => y.compareTo(x),
      };
      return order != 0
          ? order
          : b.file.details.name.compareTo(a.file.details.name);
    });

const _weekdays = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];

String monthTitle(DateTime? date) =>
    date == null ? 'No date' : '${monthNames[date.month - 1]} ${date.year}';

String dayTitle(DateTime? date, DateTime now) {
  if (date == null) return 'No date';
  bool sameDay(DateTime other) =>
      date.year == other.year &&
      date.month == other.month &&
      date.day == other.day;
  if (sameDay(now)) return 'Today';
  if (sameDay(DateTime(now.year, now.month, now.day - 1))) return 'Yesterday';
  final day = '${date.day} ${monthNames[date.month - 1]}';
  return date.year == now.year
      ? '${_weekdays[date.weekday - 1]}, $day'
      : '$day ${date.year}';
}

typedef GallerySection = PictureSection<GalleryItem>;

/// Groups [items], which are already in order, by day or by month.
List<GallerySection> gallerySections(
  List<GalleryItem> items, {
  required DateTime now,
  bool byMonth = false,
}) {
  final sections = <GallerySection>[];
  (int, int, int)? last;
  for (final item in items) {
    final date = item.date;
    final key = date == null
        ? (0, 0, 0)
        : (date.year, date.month, byMonth ? 0 : date.day);
    if (key != last) {
      last = key;
      sections.add((
        title: byMonth ? monthTitle(date) : dayTitle(date, now),
        items: [],
      ));
    }
    sections.last.items.add(item);
  }
  return sections;
}

/// What was taken on this date in earlier years, one entry a year, newest
/// first. 29 February is remembered on the 28th when a year has no 29th.
List<({int years, List<GalleryItem> items})> onThisDay(
  List<GalleryItem> items,
  DateTime now,
) {
  final leapYear = DateTime(now.year, 2, 29).month == 2;
  final alsoLeapDay = now.month == 2 && now.day == 28 && !leapYear;
  final byYear = <int, List<GalleryItem>>{};
  for (final item in items) {
    final date = item.date;
    if (date == null || date.year >= now.year || date.month != now.month) {
      continue;
    }
    if (date.day == now.day || alsoLeapDay && date.day == 29) {
      byYear.putIfAbsent(date.year, () => []).add(item);
    }
  }
  final years = byYear.keys.toList()..sort((a, b) => b.compareTo(a));
  return [
    for (final year in years) (years: now.year - year, items: byYear[year]!),
  ];
}

/// The photos and clips of one month or one year.
typedef GalleryPeriod = ({DateTime date, List<GalleryItem> items});

/// Groups [items], which are newest first, by month or by year. What has no
/// date belongs to no period.
List<GalleryPeriod> galleryPeriods(
  List<GalleryItem> items, {
  bool byYear = false,
}) {
  final periods = <GalleryPeriod>[];
  for (final item in items) {
    final date = item.date;
    if (date == null) continue;
    final start = DateTime(date.year, byYear ? 1 : date.month);
    if (periods.isEmpty || periods.last.date != start) {
      periods.add((date: start, items: []));
    }
    periods.last.items.add(item);
  }
  return periods;
}

/// The newest of [items] taken on [day] or before it, or the oldest there is
/// when all are later. Null when nothing has a date.
GalleryItem? firstOnOrBefore(List<GalleryItem> items, DateTime day) {
  final end = DateTime(day.year, day.month, day.day + 1);
  GalleryItem? oldest;
  for (final item in items) {
    final date = item.date;
    if (date == null) continue;
    if (date.isBefore(end)) return item;
    oldest = item;
  }
  return oldest;
}

/// The days from [from] to [to], as short as they can be said.
String? dateRange(DateTime? from, DateTime? to) {
  if (from == null || to == null) return null;
  String day(DateTime date, {bool month = true, bool year = true}) => [
    date.day,
    if (month) monthNames[date.month - 1],
    if (year) date.year,
  ].join(' ');
  final sameYear = from.year == to.year;
  final sameMonth = sameYear && from.month == to.month;
  if (sameMonth && from.day == to.day) return day(to);
  return '${day(from, month: !sameMonth, year: !sameYear)} – ${day(to)}';
}
