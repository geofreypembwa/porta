import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';

import '../../shared/messages.dart';
import '../../shared/text_prompt_dialog.dart';
import '../documents/document_services.dart';
import '../documents/domain/document_item.dart';
import '../files/file_operations.dart';
import '../images/domain/image_item.dart';
import '../images/image_services.dart';
import '../images/image_thumbnail.dart';
import 'pdf_arrange_pickers.dart';
import '../files/saved_message.dart';
import 'pdf_page_tools.dart';
import 'pdf_pictures.dart';

/// Opens Arrange pages: with the pages of the PDF at [reference], or empty to
/// start a new PDF. What it saves is always a new file. [onChanged] is called
/// after one was saved.
Future<void> openPdfArrange(
  BuildContext context, {
  Uri? reference,
  String? name,
  VoidCallback? onChanged,
}) async {
  if (reference != null && !FileOperations.canModify(reference)) {
    showMessage(
      context,
      'Not available for files opened through the system picker.',
    );
    return;
  }
  final messenger = ScaffoldMessenger.maybeOf(context);
  final navigator = Navigator.of(context);
  final saved = await navigator.push<Uri>(
    MaterialPageRoute(
      builder: (_) => PdfArrangeScreen(reference: reference, name: name),
    ),
  );
  if (saved == null) return;
  onChanged?.call();
  sayOpenable(
    messenger,
    navigator,
    'Saved as ${saved.pathSegments.last}',
    saved,
  );
}

/// One row: a page of a PDF, or a picture.
@immutable
class _Entry {
  const _Entry.page(this.id, this.file, this.name, int this.page)
    : picture = null,
      turns = 0;

  _Entry.picture(this.id, this.picture)
    : file = picture!.reference,
      name = picture.name,
      page = null,
      turns = 0;

  const _Entry._(
    this.id,
    this.file,
    this.name,
    this.page,
    this.picture,
    this.turns,
  );

  /// Stays with the row while it moves; the same page can be there twice.
  final int id;
  final Uri file;
  final String name;
  final int? page;
  final ImageItem? picture;
  final int turns;

  _Entry turned() => _Entry._(id, file, name, page, picture, (turns + 1) % 4);
}

class PdfArrangeScreen extends StatefulWidget {
  const PdfArrangeScreen({super.key, this.reference, this.name});

  final Uri? reference;
  final String? name;

  @override
  State<PdfArrangeScreen> createState() => _PdfArrangeScreenState();
}

class _PdfArrangeScreenState extends State<PdfArrangeScreen> {
  static const _maxUndo = 50;

  /// Replaced, never changed in place, so [_undo] can keep the earlier ones.
  List<_Entry> _entries = const [];
  final _undo = <List<_Entry>>[];
  final _documents = <Uri, PdfDocument>{};
  final _scroll = ScrollController();
  int _nextId = 0;
  bool _busy = false;
  String? _failure;

  @override
  void initState() {
    super.initState();
    final reference = widget.reference;
    if (reference != null) unawaited(_openFirst(reference));
  }

  @override
  void dispose() {
    _scroll.dispose();
    for (final document in _documents.values) {
      unawaited(document.dispose());
    }
    super.dispose();
  }

  Future<void> _openFirst(Uri reference) async {
    setState(() => _busy = true);
    try {
      final document = await _open(reference);
      if (document == null) return;
      final total = document.pages.length;
      if (total > PdfPageTools.maxPages) {
        throw const PdfToolException(
          'This PDF has more than ${PdfPageTools.maxPages} pages, which is too many to arrange.',
        );
      }
      setState(
        () => _entries = _pages(reference, widget.name, [
          for (var page = 1; page <= total; page++) page,
        ]),
      );
    } on PdfToolException catch (error) {
      if (mounted) setState(() => _failure = error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  List<_Entry> _pages(Uri file, String? name, List<int> pages) => [
    for (final page in pages)
      _Entry.page(_nextId++, file, name ?? file.pathSegments.last, page),
  ];

  /// The PDF at [reference], opened once and kept for its page pictures. Null
  /// when this screen closed meanwhile.
  Future<PdfDocument?> _open(Uri reference) async {
    final known = _documents[reference];
    if (known != null) return known;
    await pdfrxFlutterInitialize();
    final PdfDocument document;
    try {
      document = await PdfDocument.openFile(reference.toFilePath());
    } on PdfPasswordException {
      throw const PdfToolException(
        'A protected PDF cannot be changed. PORTA does not remove passwords.',
      );
    } on Exception {
      throw const PdfToolException('This PDF could not be read.');
    }
    if (!mounted) {
      await document.dispose();
      return null;
    }
    return _documents[reference] = document;
  }

  void _change(List<_Entry> entries) => setState(() {
    _undo.add(_entries);
    if (_undo.length > _maxUndo) _undo.removeAt(0);
    _entries = entries;
  });

  void _append(List<_Entry> added) {
    if (_entries.length + added.length > PdfPageTools.maxPages) {
      showMessage(context, 'That is more than ${PdfPageTools.maxPages} pages.');
      return;
    }
    _change([..._entries, ...added]);
    // The new rows are at the end: show them.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      }
    });
  }

  Future<void> _addPdf() async {
    final library = DocumentScope.read(context)?.loadedLibrary;
    if (library == null) return;
    final item = await Navigator.of(context).push<DocumentItem>(
      MaterialPageRoute(builder: (_) => PdfChooserScreen(library: library)),
    );
    if (item == null || !mounted) return;
    final sources = {
      for (final entry in _entries)
        if (entry.page != null) entry.file,
      item.reference,
    };
    if (sources.length > PdfPageTools.maxSources) {
      showMessage(
        context,
        'One PDF can take pages from at most ${PdfPageTools.maxSources} others.',
      );
      return;
    }
    setState(() => _busy = true);
    PdfDocument? document;
    try {
      document = await _open(item.reference);
    } on PdfToolException catch (error) {
      if (mounted) showMessage(context, error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (document == null || !mounted) return;
    final total = document.pages.length;
    final pages = await showDialog<List<int>>(
      context: context,
      builder: (_) => PageRangeDialog(name: item.name, total: total),
    );
    if (pages == null || pages.isEmpty || !mounted) return;
    _append(_pages(item.reference, item.name, pages));
  }

  Future<void> _addPictures() async {
    final library = ImageScope.read(context)?.loadedLibrary;
    if (library == null) return;
    final room =
        PdfPageTools.maxPicturePages -
        _entries.where((entry) => entry.picture != null).length;
    if (room <= 0) {
      showMessage(
        context,
        'One PDF can take at most ${PdfPageTools.maxPicturePages} pictures.',
      );
      return;
    }
    final items = await Navigator.of(context).push<List<ImageItem>>(
      MaterialPageRoute(
        builder: (_) => PictureChooserScreen(library: library, limit: room),
      ),
    );
    if (items == null || items.isEmpty || !mounted) return;
    _append([for (final item in items) _Entry.picture(_nextId++, item)]);
  }

  void _move(int from, int to) {
    if (from == to) return;
    final next = [..._entries];
    next.insert(to, next.removeAt(from));
    _change(next);
  }

  Future<void> _moveTo(int from) async {
    final entry = _entries[from];
    final typed = await showTextPrompt(
      context,
      title: 'Move page ${from + 1}',
      label: 'New place, 1 to ${_entries.length}',
      action: 'Move',
    );
    if (typed == null || !mounted) return;
    final place = int.tryParse(typed.trim());
    if (place == null || place < 1 || place > _entries.length) {
      showMessage(context, 'Type a number from 1 to ${_entries.length}.');
      return;
    }
    final now = _entries.indexWhere((other) => other.id == entry.id);
    if (now >= 0) _move(now, place - 1);
  }

  void _act(int index, String action) {
    switch (action) {
      case 'turn':
        _change([..._entries]..[index] = _entries[index].turned());
      case 'move':
        unawaited(_moveTo(index));
      case 'remove':
        _change([..._entries]..removeAt(index));
    }
  }

  /// `report (arranged).pdf`, or a new PDF's first file with `.pdf`.
  String get _suggestedName {
    final name = widget.name ?? _entries.first.name;
    final dot = name.lastIndexOf('.');
    final stem = dot > 0 ? name.substring(0, dot) : name;
    return widget.reference == null ? '$stem.pdf' : '$stem (arranged).pdf';
  }

  Future<void> _save() async {
    final beside = widget.reference ?? _entries.first.file;
    final platform = ImageScope.read(context)?.platform;
    final typed = await showTextPrompt(
      context,
      title: 'Save as a new PDF',
      label: 'File name',
      action: 'Save',
      initial: _suggestedName,
      maxLength: 200,
      fileName: true,
    );
    if (typed == null || !mounted) return;
    final plain = typed.trim();
    final name = plain.toLowerCase().endsWith('.pdf') ? plain : '$plain.pdf';
    final problem = plain.isEmpty
        ? FileOperationFailure.invalidName
        : FileOperations.checkName(name);
    if (problem != null) {
      showMessage(context, problem.message);
      return;
    }
    setState(() => _busy = true);
    String message;
    try {
      final bytes = await PdfPageTools.build([
        for (final entry in _entries)
          if (entry.picture case final picture?)
            PdfPictureChoice(
              () => pictureForPdf(picture.file, platform!),
              quarterTurns: entry.turns,
            )
          else
            PdfPageChoice(
              entry.file.toFilePath(),
              entry.page!,
              quarterTurns: entry.turns,
            ),
      ]);
      final saved = await FileOperations.saveNewNextTo(beside, name, bytes);
      if (mounted) Navigator.of(context).pop(saved);
      return;
    } on PdfToolException catch (error) {
      message = error.message;
    } on FileOperationException catch (error) {
      message = error.message;
    } on Object {
      message = 'PORTA could not make the new PDF.';
    }
    if (!mounted) return;
    setState(() => _busy = false);
    showMessage(context, message);
  }

  Future<void> _leave() async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Discard your changes?'),
        content: const Text(
          'No new PDF is saved. Your files stay as they are.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('Keep arranging'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Discard'),
          ),
        ],
      ),
    );
    if (sure == true && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final canAddPdf = DocumentScope.read(context)?.loadedLibrary != null;
    final images = ImageScope.read(context);
    // Only Android can write the JPEG a picture page is made of.
    final canAddPictures =
        images?.loadedLibrary != null && images!.platform.android;
    return PopScope(
      canPop: _undo.isEmpty && !(_busy && _entries.isNotEmpty),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_busy) unawaited(_leave());
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(widget.reference == null ? 'New PDF' : 'Arrange pages'),
          actions: [
            IconButton(
              tooltip: 'Undo',
              onPressed: _busy || _undo.isEmpty
                  ? null
                  : () => setState(() => _entries = _undo.removeLast()),
              icon: const Icon(Icons.undo),
            ),
            TextButton(
              onPressed:
                  _busy ||
                      _entries.isEmpty ||
                      (widget.reference != null && _undo.isEmpty)
                  ? null
                  : _save,
              child: const Text('Save'),
            ),
          ],
        ),
        body: SafeArea(
          child: _failure != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(_failure!, textAlign: TextAlign.center),
                  ),
                )
              : Column(
                  children: [
                    SizedBox(
                      height: 4,
                      child: _busy ? const LinearProgressIndicator() : null,
                    ),
                    Expanded(child: _list(context)),
                    if (canAddPdf || canAddPictures)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                        child: Wrap(
                          alignment: WrapAlignment.center,
                          spacing: 12,
                          runSpacing: 4,
                          children: [
                            if (canAddPdf)
                              OutlinedButton.icon(
                                onPressed: _busy ? null : _addPdf,
                                icon: const Icon(Icons.picture_as_pdf_outlined),
                                label: const Text('Add from a PDF'),
                              ),
                            if (canAddPictures)
                              OutlinedButton.icon(
                                onPressed: _busy ? null : _addPictures,
                                icon: const Icon(
                                  Icons.add_photo_alternate_outlined,
                                ),
                                label: const Text('Add pictures'),
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
        ),
      ),
    );
  }

  Widget _list(BuildContext context) {
    if (_entries.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            _busy ? 'Opening PDF…' : 'No pages yet. Add pages from your PDFs or pictures, then put them in order.',
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    return AbsorbPointer(
      absorbing: _busy,
      child: ReorderableListView.builder(
        scrollController: _scroll,
        buildDefaultDragHandles: false,
        itemCount: _entries.length,
        onReorderItem: _move,
        itemBuilder: (context, index) => _row(context, index),
      ),
    );
  }

  Widget _row(BuildContext context, int index) {
    final entry = _entries[index];
    final page = entry.page;
    return Material(
      key: ValueKey(entry.id),
      color: Colors.transparent,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            const SizedBox(width: 16),
            SizedBox(
              width: 64,
              height: 84,
              child: RotatedBox(
                quarterTurns: entry.turns,
                child: page != null
                    ? PdfPageView(
                        document: _documents[entry.file],
                        pageNumber: page,
                        maximumDpi: 72,
                        decoration: const BoxDecoration(color: Colors.white),
                      )
                    : ImageThumbnail(
                        file: entry.picture!.file,
                        version: entry.picture!.signature,
                        fit: BoxFit.contain,
                      ),
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${index + 1}',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  Text(
                    page == null ? entry.name : 'Page $page · ${entry.name}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            PopupMenuButton<String>(
              tooltip: 'Options for page ${index + 1}',
              onSelected: (action) => _act(index, action),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'turn', child: Text('Rotate right')),
                PopupMenuItem(value: 'move', child: Text('Move to…')),
                PopupMenuItem(value: 'remove', child: Text('Remove')),
              ],
            ),
            ReorderableDragStartListener(
              index: index,
              child: const Padding(
                padding: EdgeInsets.all(12),
                child: Icon(Icons.drag_handle, semanticLabel: 'Drag to move'),
              ),
            ),
            const SizedBox(width: 4),
          ],
        ),
      ),
    );
  }
}
