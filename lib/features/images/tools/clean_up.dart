import '../../cleanup/same_files.dart';
import '../domain/image_item.dart';

export '../../cleanup/same_files.dart' show compareWorthKeeping, sameContents;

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
    set.sort(
      (a, b) => compareWorthKeeping(a.reference, b.reference, a.date, b.date),
    );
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
