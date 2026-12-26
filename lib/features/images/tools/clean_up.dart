import '../../cleanup/same_files.dart';
import '../domain/image_item.dart';

export '../../cleanup/same_files.dart' show sameContents;

/// Which copy of a set is worth keeping: the camera's, then the oldest, then
/// the one with the shortest path.
int _keepFirst(ImageItem a, ImageItem b) {
  bool camera(ImageItem item) =>
      item.reference.path.toLowerCase().contains('/dcim/');
  if (camera(a) != camera(b)) return camera(a) ? -1 : 1;
  final dates = switch ((a.date, b.date)) {
    (final x?, final y?) => x.compareTo(y),
    (null, null) => 0,
    (null, _) => 1,
    _ => -1,
  };
  if (dates != 0) return dates;
  final length = a.reference.path.length.compareTo(b.reference.path.length);
  return length != 0 ? length : a.reference.path.compareTo(b.reference.path);
}

/// Sets of pictures that are byte for byte the same, the one to keep first and
/// the sets that waste the most space first. Only files PORTA reaches by path
/// are compared, and nothing is changed.
Future<List<List<ImageItem>>> findSameImages(
  Iterable<ImageItem> items, {
  bool Function()? stop,
}) async {
  final found = await findSameFiles<ImageItem>(
    items,
    size: (item) => item.details.byteLength,
    reference: (item) => item.reference,
    stop: stop,
  );
  for (final set in found) {
    set.sort(_keepFirst);
  }
  return found;
}

/// The [limit] pictures that take the most space.
List<ImageItem> largestImages(Iterable<ImageItem> items, {int limit = 100}) {
  final sized = [
    for (final item in items)
      if ((item.details.byteLength ?? 0) > 0) item,
  ]..sort((a, b) => b.details.byteLength!.compareTo(a.details.byteLength!));
  return sized.take(limit).toList();
}
