import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';

import '../documents/document_services.dart';
import '../documents/presentation/reader_text.dart';

/// A text-only view of an open PDF: each page's text, reflowed to the screen
/// width, at a size the reader chooses. Nothing is drawn from the page, so it
/// is for reading, not for layout. A page with no text (a scan) says so.
class PdfReaderScreen extends StatelessWidget {
  const PdfReaderScreen({
    super.key,
    required this.document,
    this.startPage = 1,
  });

  final PdfDocument document;
  final int startPage;

  @override
  Widget build(BuildContext context) {
    final store = DocumentScope.read(context)?.store;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Reader view'),
        actions: const [ReaderSizeControls()],
      ),
      body: SafeArea(
        child: store == null
            ? _PagesText(document: document, scale: 1, startPage: startPage)
            : ListenableBuilder(
                listenable: store,
                builder: (context, _) => _PagesText(
                  document: document,
                  scale: store.readerScale,
                  startPage: startPage,
                ),
              ),
      ),
    );
  }
}

class _PagesText extends StatefulWidget {
  const _PagesText({
    required this.document,
    required this.scale,
    required this.startPage,
  });

  final PdfDocument document;
  final double scale;
  final int startPage;

  @override
  State<_PagesText> createState() => _PagesTextState();
}

class _PagesTextState extends State<_PagesText> {
  final _texts = <int, Future<List<String>>>{};

  /// The first page shown. Earlier pages are one tap away, because a list of
  /// text of unknown height cannot jump to a page.
  late int _from = (widget.startPage - 1).clamp(
    0,
    widget.document.pages.length - 1,
  );

  Future<List<String>> _textOf(int index) =>
      _texts.putIfAbsent(index, () async {
        final page = widget.document.pages[index];
        try {
          return reflowText((await page.loadText())?.fullText ?? '');
        } on Object {
          return const [];
        }
      });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final count = widget.document.pages.length;
    final base = theme.textTheme.bodyLarge!;
    return ListView.builder(
      key: const PageStorageKey('pdf-reader'),
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 48),
      itemCount: count - _from + (_from > 0 ? 1 : 0),
      itemBuilder: (context, position) {
        if (_from > 0 && position == 0) {
          return Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => setState(() => _from = 0),
              icon: const Icon(Icons.keyboard_arrow_up),
              label: Text('Show earlier pages (1–$_from)'),
            ),
          );
        }
        final index = _from + position - (_from > 0 ? 1 : 0);
        return _page(context, theme, base, index, count);
      },
    );
  }

  Widget _page(
    BuildContext context,
    ThemeData theme,
    TextStyle base,
    int index,
    int count,
  ) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 12, bottom: 8),
              child: Text(
                'Page ${index + 1} of $count',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: theme.colorScheme.primary,
                ),
              ),
            ),
            FutureBuilder<List<String>>(
              future: _textOf(index),
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: LinearProgressIndicator(),
                  );
                }
                final paragraphs = snapshot.data ?? const [];
                if (paragraphs.isEmpty) {
                  return Text(
                    'No text on this page. It may be a scan or a picture.',
                    style: base.copyWith(
                      fontStyle: FontStyle.italic,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final paragraph in paragraphs)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: SelectableText(
                          paragraph,
                          style: base.copyWith(
                            fontSize: (base.fontSize ?? 16) * widget.scale,
                            height: 1.5,
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
            const Divider(),
          ],
        ),
      ),
    );
  }
}
