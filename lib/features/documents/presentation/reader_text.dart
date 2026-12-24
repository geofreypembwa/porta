import 'package:material_ui/material_ui.dart';

import '../data/document_store.dart';
import '../document_services.dart';

/// Turns the text of a PDF page into paragraphs that reflow to any width.
/// PDF text arrives broken into lines of the page's width, so lines inside a
/// paragraph are joined, and a word split with a hyphen at a line end is
/// put back together. Blank lines start a new paragraph.
List<String> reflowText(String text) {
  final paragraphs = <String>[];
  for (final block in text.split(RegExp(r'(?:\r?\n[ \t]*){2,}'))) {
    final lines = block
        .split(RegExp(r'\r?\n'))
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList();
    if (lines.isEmpty) continue;
    final buffer = StringBuffer(lines.first);
    for (final line in lines.skip(1)) {
      final soFar = buffer.toString();
      final hyphenated =
          RegExp(r'[A-Za-zÀ-ÿ]-$').hasMatch(soFar) &&
          RegExp(r'^[a-zà-ÿ]').hasMatch(line);
      if (hyphenated) {
        buffer.clear();
        buffer.write(soFar.substring(0, soFar.length - 1));
        buffer.write(line);
      } else {
        buffer.write(' $line');
      }
    }
    paragraphs.add(buffer.toString());
  }
  return paragraphs;
}

/// Smaller and larger text buttons for the reader views. The size is kept in
/// the document settings, so it is the same the next time.
class ReaderSizeControls extends StatelessWidget {
  const ReaderSizeControls({super.key});

  static const _step = 0.2;

  @override
  Widget build(BuildContext context) {
    final store = DocumentScope.read(context)?.store;
    if (store == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        void change(double by) =>
            store.setReaderScale(store.readerScale + by).catchError((_) {});
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: 'Smaller text',
              onPressed: store.readerScale > DocumentStore.minReaderScale + 0.01
                  ? () => change(-_step)
                  : null,
              icon: const Icon(Icons.text_decrease),
            ),
            IconButton(
              tooltip: 'Larger text',
              onPressed: store.readerScale < DocumentStore.maxReaderScale - 0.01
                  ? () => change(_step)
                  : null,
              icon: const Icon(Icons.text_increase),
            ),
          ],
        );
      },
    );
  }
}

/// The reader text scale for [context]'s settings, or 1 without any.
double readerScaleOf(BuildContext context) =>
    DocumentScope.read(context)?.store.readerScale ?? 1;
