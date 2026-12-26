import '../../../shared/file_labels.dart';
import 'gallery_item.dart';

/// A few pictures that belong together, played one after another. [id] names a
/// date or a period, never a file, so hiding one stores nothing about files.
typedef Memory = ({
  String id,
  String title,
  String subtitle,
  List<GalleryItem> items,
});

/// What an album made of [memory] is called: its date or period, which stays
/// true, unlike "2 years ago".
String memoryName(Memory memory) {
  final date = memory.items.first.date!;
  final month = monthNames[date.month - 1];
  if (memory.id.startsWith('month:')) return '$month ${date.year}';
  if (memory.id.startsWith('year:')) return '${date.year}';
  return '${date.day} $month ${date.year}';
}

/// The longest a memory gets.
const memoryLength = 20;

/// What there is to remember at [now], worked out from dates alone and the
/// same all day. [items] are newest first; memories play oldest first.
List<Memory> memoriesAt(
  List<GalleryItem> items,
  DateTime now, {
  Set<String> hidden = const {},
}) {
  final memories = <Memory>[];
  void add(String id, String title, String subtitle, List<GalleryItem> from) {
    if (from.isNotEmpty && !hidden.contains(id)) {
      memories.add((
        id: id,
        title: title,
        subtitle: subtitle,
        items: _spread(from.reversed.toList()),
      ));
    }
  }

  for (final (:years, items: day) in onThisDay(items, now)) {
    add(
      'day:${_day(day.first.date!)}',
      'On this day',
      years == 1 ? '1 year ago' : '$years years ago',
      day,
    );
  }

  final month = [
    for (final item in items)
      if (item.date case final date?
          when date.year == now.year - 1 && date.month == now.month)
        item,
  ];
  if (month.length >= 5) {
    add(
      'month:${now.year - 1}-${now.month}',
      '${monthNames[now.month - 1]} last year',
      '${now.year - 1}',
      month,
    );
  }

  // A day with many pictures, not one of the last week. Another one each day.
  final weekAgo = DateTime(now.year, now.month, now.day - 7);
  final days = <String, List<GalleryItem>>{};
  for (final item in items) {
    final date = item.date;
    if (date != null && date.isBefore(weekAgo)) {
      days.putIfAbsent(_day(date), () => []).add(item);
    }
  }
  final busy = [
    for (final day in days.values)
      if (day.length >= 8) day,
  ];
  if (busy.isNotEmpty) {
    final turn = DateTime.utc(
      now.year,
      now.month,
      now.day,
    ).difference(DateTime.utc(2000)).inDays;
    final day = busy[turn % busy.length];
    final date = day.first.date!;
    add(
      'busy:${_day(date)}',
      'A busy day',
      '${date.day} ${monthNames[date.month - 1]} ${date.year}',
      day,
    );
  }

  final year = [
    for (final item in items)
      if (item.date?.year == now.year - 1) item,
  ];
  if (year.length >= 12) {
    add('year:${now.year - 1}', '${now.year - 1}', 'A look back', year);
  }
  return memories;
}

String _day(DateTime date) => '${date.year}-${date.month}-${date.day}';

/// At most [memoryLength] of them, taken evenly from start to end.
List<GalleryItem> _spread(List<GalleryItem> items) =>
    items.length <= memoryLength
    ? items
    : [
        for (var i = 0; i < memoryLength; i++)
          items[i * (items.length - 1) ~/ (memoryLength - 1)],
      ];
