import 'package:material_ui/material_ui.dart';

import '../../shared/file_labels.dart';
import '../documents/data/document_library.dart';
import '../documents/domain/document_item.dart';
import '../files/file_operations.dart';
import '../images/data/image_library.dart';
import '../images/domain/image_item.dart';
import '../images/image_thumbnail.dart';
import 'pdf_file_tools.dart';
import 'pdf_page_tools.dart';
import 'pdf_pictures.dart';

/// Lets the person choose one of the PDFs PORTA knows. Null when cancelled.
class PdfChooserScreen extends StatefulWidget {
  const PdfChooserScreen({super.key, required this.library});

  final DocumentLibrary library;

  @override
  State<PdfChooserScreen> createState() => _PdfChooserScreenState();
}

class _PdfChooserScreenState extends State<PdfChooserScreen> {
  String _query = '';

  @override
  void initState() {
    super.initState();
    widget.library.ensureLoaded();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Add pages from a PDF')),
    body: SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: TextField(
              decoration: const InputDecoration(
                labelText: 'Find a PDF',
                prefixIcon: Icon(Icons.search),
              ),
              onChanged: (value) =>
                  setState(() => _query = value.trim().toLowerCase()),
            ),
          ),
          Expanded(
            child: ListenableBuilder(
              listenable: widget.library,
              builder: (context, _) {
                final items = [
                  for (final item in widget.library.items)
                    if (item.extension == 'pdf' &&
                        FileOperations.canModify(item.reference) &&
                        item.name.toLowerCase().contains(_query))
                      item,
                ]..sort(_byName);
                if (items.isEmpty) {
                  return Center(
                    child: Text(
                      widget.library.loading ? 'Loading…' : 'No PDFs found.',
                    ),
                  );
                }
                return ListView.builder(
                  itemCount: items.length,
                  itemBuilder: (context, index) {
                    final item = items[index];
                    return ListTile(
                      leading: const Icon(Icons.picture_as_pdf_outlined),
                      title: Text(
                        item.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(sizeLabel(item.details.byteLength)),
                      onTap: () => Navigator.pop(context, item),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    ),
  );

  static int _byName(DocumentItem a, DocumentItem b) =>
      a.name.toLowerCase().compareTo(b.name.toLowerCase());
}

/// Lets the person choose pictures, in the order they are tapped. At most
/// [limit]. Null when cancelled.
class PictureChooserScreen extends StatefulWidget {
  const PictureChooserScreen({
    super.key,
    required this.library,
    required this.limit,
  });

  final ImageLibrary library;
  final int limit;

  @override
  State<PictureChooserScreen> createState() => _PictureChooserScreenState();
}

class _PictureChooserScreenState extends State<PictureChooserScreen> {
  final _chosen = <ImageItem>[];
  List<ImageItem>? _sortedFrom;
  List<ImageItem> _sorted = const [];

  @override
  void initState() {
    super.initState();
    widget.library.ensureLoaded();
  }

  /// Newest first. Sorted again only when the library changes, not on a tap.
  List<ImageItem> get _items {
    final all = widget.library.items;
    if (!identical(all, _sortedFrom)) {
      _sortedFrom = all;
      final dated = [
        for (final item in all)
          if (item.hasLocalPath &&
              pdfPictureExtensions.contains(item.extension))
            (item, item.date ?? DateTime(0)),
      ]..sort((a, b) => b.$2.compareTo(a.$2));
      _sorted = [for (final (item, _) in dated) item];
    }
    return _sorted;
  }

  int _place(ImageItem item) =>
      _chosen.indexWhere((other) => other.reference == item.reference);

  void _tap(ImageItem item) => setState(() {
    final place = _place(item);
    if (place >= 0) {
      _chosen.removeAt(place);
    } else if (_chosen.length < widget.limit) {
      _chosen.add(item);
    }
  });

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(
        _chosen.isEmpty ? 'Add pictures' : '${_chosen.length} selected',
      ),
      actions: [
        TextButton(
          onPressed: _chosen.isEmpty
              ? null
              : () => Navigator.pop(context, _chosen),
          child: const Text('Add'),
        ),
      ],
    ),
    body: SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Text(
              _chosen.length >= widget.limit
                  ? 'That is the most pictures one PDF can take.'
                  : 'Tap the pictures in the order you want them.',
            ),
          ),
          Expanded(
            child: ListenableBuilder(
              listenable: widget.library,
              builder: (context, _) {
                final items = _items;
                if (items.isEmpty) {
                  return Center(
                    child: Text(
                      widget.library.loading
                          ? 'Loading…'
                          : 'No pictures found.',
                    ),
                  );
                }
                return GridView.builder(
                  padding: const EdgeInsets.all(8),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 130,
                    mainAxisSpacing: 6,
                    crossAxisSpacing: 6,
                  ),
                  itemCount: items.length,
                  itemBuilder: (context, index) => _tile(context, items[index]),
                );
              },
            ),
          ),
        ],
      ),
    ),
  );

  Widget _tile(BuildContext context, ImageItem item) {
    final colors = Theme.of(context).colorScheme;
    final place = _place(item);
    return Semantics(
      button: true,
      selected: place >= 0,
      label: item.name,
      child: InkWell(
        onTap: () => _tap(item),
        child: Stack(
          fit: StackFit.expand,
          children: [
            ImageThumbnail(file: item.file, version: item.signature),
            if (place >= 0) ...[
              DecoratedBox(
                decoration: BoxDecoration(
                  border: Border.all(color: colors.primary, width: 4),
                ),
              ),
              Positioned(
                top: 6,
                right: 6,
                child: CircleAvatar(
                  radius: 13,
                  backgroundColor: colors.primary,
                  foregroundColor: colors.onPrimary,
                  child: Text('${place + 1}'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Asks which of [total] pages to add. Gives them in the order typed.
class PageRangeDialog extends StatefulWidget {
  const PageRangeDialog({super.key, required this.name, required this.total});

  final String name;
  final int total;

  @override
  State<PageRangeDialog> createState() => _PageRangeDialogState();
}

class _PageRangeDialogState extends State<PageRangeDialog> {
  final _pages = TextEditingController();
  String? _problem;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _submit() {
    final typed = _pages.text.trim();
    try {
      Navigator.pop(context, [
        if (typed.isEmpty)
          for (var page = 1; page <= widget.total; page++) page
        else
          for (final group in parsePageGroups(typed, widget.total)) ...group,
      ]);
    } on PdfToolException catch (error) {
      setState(() => _problem = error.message);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Which pages?'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${widget.name} has ${widget.total} '
            '${widget.total == 1 ? 'page' : 'pages'}.',
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _pages,
            autofocus: true,
            decoration: InputDecoration(
              labelText: 'Pages',
              helperText: 'Leave empty for all pages, or type 1-3, 5',
              helperMaxLines: 3,
              errorText: _problem,
              errorMaxLines: 3,
            ),
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _submit, child: const Text('Add')),
    ],
  );
}
