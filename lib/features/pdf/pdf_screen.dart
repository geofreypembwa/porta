import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';

import '../viewers/reader_shell.dart';
import '../viewers/viewer_chrome.dart';

import 'package:pdfrx/pdfrx.dart';

import '../../shared/text_prompt_dialog.dart';
import '../documents/data/document_notes.dart';
import '../documents/data/document_store.dart';
import '../documents/document_services.dart';
import '../documents/domain/document_item.dart';
import '../convert/convert_actions.dart';
import '../documents/reading_tracker.dart';
import '../files/file_access.dart';
import '../files/file_operations.dart';
import '../files/file_printing.dart';
import 'pdf_lead_layout.dart';
import 'pdf_marks.dart';
import 'pdf_page_tools.dart';
import 'pdf_reader_screen.dart';
import 'pdf_reading_options.dart';
import 'pdf_tools_sheet.dart';
import '../../shared/messages.dart';

class PdfScreen extends StatefulWidget {
  const PdfScreen({super.key, required this.file});

  final SelectedFile file;

  @override
  State<PdfScreen> createState() => _PdfScreenState();
}

class _PdfScreenState extends State<PdfScreen> {
  final _controller = PdfViewerController();
  late final _searcher = PdfTextSearcher(_controller);
  PdfDocumentRefDirect? _documentRef;
  DocumentPathLease? _lease;
  String? _failure;
  int _page = 1;
  bool _ready = false;
  bool _searchOpen = false;

  /// The tallest the top bar has been. The phone's status bar comes and goes,
  /// and the pages must not move with it.
  double _lead = 0;

  /// The viewer holds the focus, so the find field has to ask for it.
  final _searchFocus = FocusNode();
  bool _passwordRequested = false;
  ReadingTracker? _tracker;
  bool _resumeOffered = false;
  Future<List<PdfOutlineNode>>? _outline;
  DocumentStore? _store;
  DocumentNotes? _notes;
  bool _hasSelection = false;
  PageTone _tone = PageTone.original;
  bool _horizontal = false;
  PagingMode _paging = PagingMode.continuous;

  /// The slider's value while a finger is on it; the page changes on release.
  double? _dragPage;

  bool get _allowsText => _documentRef?.document.permissions == null;

  @override
  void initState() {
    super.initState();
    _tracker = ReadingTracker.of(context, widget.file);
    final services = DocumentScope.read(context);
    _store = services?.store;
    _notes = services?.notes;
    _tone = _store?.pageTone ?? PageTone.original;
    _horizontal = _store?.pagesHorizontal ?? false;
    _paging = _store?.pagingFor('pdf') ?? PagingMode.continuous;
    unawaited(_open());
  }

  Future<void> _open() async {
    DocumentPathLease? lease;
    PdfDocument? document;
    try {
      lease = await widget.file.openDocumentPath();
      if (!mounted) return;
      await pdfrxFlutterInitialize();
      if (!mounted) return;
      document = await PdfDocument.openFile(
        lease.path,
        passwordProvider: _requestPassword,
      );
      if (!mounted) return;
      if (document.pages.isEmpty) {
        _showError('This PDF has no pages.');
        return;
      }
      final ref = PdfDocumentRefDirect(
        document,
        autoDispose: false,
        key: PdfDocumentRefKey('Porta PDF', [document]),
      );
      setState(() {
        _documentRef = ref;
        _lease = lease;
      });
      document = null;
      lease = null;
    } on FileReadException catch (error) {
      _showError(
        error.failure == FileReadFailure.tooLarge
            ? 'This PDF exceeds the 256 MB limit for Android documents.'
            : 'PORTA could not read the selected PDF.',
      );
    } on PdfPasswordException {
      _showError('The PDF stayed locked. Open it again to enter the password.');
    } on PdfException {
      _showError(
        'PORTA could not read this PDF. It may be damaged or use an unsupported security method.',
      );
    } on Object {
      _showError('The PDF reader could not open this document.');
    } finally {
      await _release(document, lease);
    }
  }

  Future<void> _release(PdfDocument? document, DocumentPathLease? lease) async {
    try {
      await document?.dispose();
    } finally {
      await lease?.release?.call();
    }
  }

  void _showError(String message) {
    if (mounted) setState(() => _failure = message);
  }

  Future<String?> _requestPassword() {
    if (!mounted) return Future.value();
    final retry = _passwordRequested;
    _passwordRequested = true;
    var password = '';
    return showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          retry ? 'Try the PDF password again' : 'Enter PDF password',
        ),
        content: TextField(
          autofocus: true,
          obscureText: true,
          enableSuggestions: false,
          autocorrect: false,
          decoration: const InputDecoration(labelText: 'Password'),
          onChanged: (value) => password = value,
          onSubmitted: (value) => Navigator.pop(dialogContext, value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, password),
            child: const Text('Unlock'),
          ),
        ],
      ),
    );
  }

  void _viewReady(PdfDocument document, PdfViewerController controller) {
    if (!mounted) return;
    setState(() => _ready = true);
    if (_resumeOffered) return;
    _resumeOffered = true;
    // The viewer opens at the first page; show the room above it too.
    if (!_horizontal && controller.pageNumber == 1) {
      unawaited(controller.goToPosition(documentOffset: Offset.zero));
    }
    _tracker?.offerResume(context, (position) {
      if (position.unit == PositionUnit.page) {
        unawaited(_goToPage(position.index + 1));
      }
    });
  }

  void _changePage(int? page) {
    if (mounted && page != null && page != _page) {
      setState(() => _page = page);
      _tracker?.update(
        PositionUnit.page,
        page - 1,
        total: _documentRef?.document.pages.length,
      );
    }
  }

  Future<void> _jumpToPage() async {
    final total = _documentRef?.document.pages.length ?? 0;
    final text = await showTextPrompt(
      context,
      title: 'Go to page',
      label: 'Page number (1 to $total)',
      action: 'Go',
      maxLength: 7,
    );
    if (text == null || !mounted) return;
    final page = int.tryParse(text.trim());
    if (page == null || page < 1 || page > total) {
      showMessage(context, 'Enter a page number from 1 to $total.');
      return;
    }
    await _goToPage(page);
  }

  bool get _bookmarked =>
      _tracker?.store
          .bookmarks(_tracker!.reference)
          .any((b) => b.unit == PositionUnit.page && b.index == _page - 1) ??
      false;

  Future<void> _toggleBookmark() async {
    final tracker = _tracker;
    if (tracker == null) return;
    final store = tracker.store;
    final existing = store
        .bookmarks(tracker.reference)
        .where((b) => b.unit == PositionUnit.page && b.index == _page - 1)
        .firstOrNull;
    try {
      if (existing != null) {
        await store.removeBookmark(tracker.reference, existing);
      } else {
        await store.addBookmark(
          tracker.reference,
          DocumentBookmark(
            unit: PositionUnit.page,
            index: _page - 1,
            label: 'Page $_page',
            created: DateTime.now(),
          ),
        );
      }
      if (mounted) setState(() {});
    } on Object {
      if (mounted) {
        showMessage(context, 'The bookmark could not be saved.');
      }
    }
  }

  /// The document's own outline, and PORTA bookmarks, in one sheet.
  void _showContents() {
    final document = _documentRef?.document;
    if (document == null) return;
    _outline ??= document.loadOutline();
    final tracker = _tracker;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheet) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.6,
        maxChildSize: 0.95,
        builder: (context, scroll) => FutureBuilder<List<PdfOutlineNode>>(
          future: _outline,
          builder: (context, snapshot) {
            final entries = <(int, PdfOutlineNode)>[];
            void flatten(List<PdfOutlineNode> nodes, int depth) {
              for (final node in nodes) {
                if (entries.length >= 2000) return;
                entries.add((depth, node));
                flatten(node.children, depth + 1);
              }
            }

            flatten(snapshot.data ?? const [], 0);
            final bookmarks =
                tracker?.store.bookmarks(tracker.reference) ?? const [];
            return ListView(
              controller: scroll,
              children: [
                ListTile(
                  title: Text(
                    'Contents',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                if (snapshot.connectionState != ConnectionState.done)
                  const ListTile(title: Text('Reading the outline…'))
                else if (snapshot.hasError || entries.isEmpty)
                  const ListTile(
                    title: Text('This PDF has no outline.'),
                    subtitle: Text('Use bookmarks to mark pages yourself.'),
                  )
                else
                  for (final (depth, node) in entries)
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsetsDirectional.only(
                        start: 16.0 + 16 * depth.clamp(0, 6),
                        end: 16,
                      ),
                      title: Text(
                        node.title.isEmpty ? 'Untitled' : node.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: node.dest == null
                          ? null
                          : Text('${node.dest!.pageNumber}'),
                      enabled: node.dest != null,
                      onTap: node.dest == null
                          ? null
                          : () {
                              Navigator.pop(sheet);
                              unawaited(_goToPage(node.dest!.pageNumber));
                            },
                    ),
                if (tracker != null) ...[
                  const Divider(),
                  ListTile(
                    title: Text(
                      'Bookmarks',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    subtitle: const Text(
                      'Saved in PORTA only. The PDF is not changed.',
                    ),
                  ),
                  if (bookmarks.isEmpty)
                    const ListTile(title: Text('No bookmarks yet.')),
                  for (final bookmark in bookmarks)
                    ListTile(
                      leading: const Icon(Icons.bookmark_outline),
                      title: Text(bookmark.label),
                      onTap: () {
                        Navigator.pop(sheet);
                        unawaited(_goToPage(bookmark.index + 1));
                      },
                      trailing: IconButton(
                        tooltip: 'Remove bookmark',
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () async {
                          Navigator.pop(sheet);
                          await tracker.store.removeBookmark(
                            tracker.reference,
                            bookmark,
                          );
                          if (mounted) setState(() {});
                        },
                      ),
                    ),
                ],
                if (_notes != null && _reference != null)
                  ..._notesSection(sheet),
              ],
            );
          },
        ),
      ),
    );
  }

  // Marks and notes ---------------------------------------------------------
  //
  // Highlights, underlines, strikethroughs and notes are kept by PORTA beside
  // the file (see DocumentNotes). The PDF itself is never written.

  Uri? get _reference => _tracker?.reference;

  bool get _canMark => _notes != null && _reference != null && _allowsText;

  void _selectionChanged(PdfTextSelection selection) {
    final has = selection.hasSelectedText;
    if (has == _hasSelection) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && has != _hasSelection) setState(() => _hasSelection = has);
    });
  }

  void _paintMarks(Canvas canvas, Rect pageRect, PdfPage page) {
    final notes = _notes;
    final reference = _reference;
    if (notes == null || reference == null) return;
    paintDocumentMarks(
      canvas,
      pageRect,
      page,
      notes.marksOnPage(reference, page.pageNumber),
    );
  }

  Widget _markBar() => Material(
    color: Theme.of(context).colorScheme.secondaryContainer,
    child: Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final kind in MarkKind.values)
          TextButton.icon(
            onPressed: () => unawaited(_markSelection(kind)),
            icon: Icon(switch (kind) {
              MarkKind.highlight => Icons.format_color_fill,
              MarkKind.underline => Icons.format_underlined,
              MarkKind.strike => Icons.format_strikethrough,
              MarkKind.note => Icons.note_add_outlined,
            }),
            label: Text(kind.label),
          ),
      ],
    ),
  );

  Future<void> _markSelection(MarkKind kind) async {
    final notes = _notes;
    final reference = _reference;
    if (notes == null || reference == null) return;
    final delegate = _controller.textSelectionDelegate;
    final ranges = await delegate.getSelectedTextRanges();
    if (!mounted || ranges.isEmpty) return;
    var note = '';
    if (kind == MarkKind.note) {
      final text = await showTextPrompt(
        context,
        title: 'Add a note',
        label: 'Your note',
        action: 'Save',
        maxLength: DocumentMark.maxNote,
        maxLines: 4,
      );
      if (text == null || text.trim().isEmpty || !mounted) return;
      note = text.trim();
    }
    final marks = marksFromRanges(kind, ranges, note: note);
    try {
      await notes.add(reference, marks);
    } on Object {
      if (mounted) {
        showMessage(
          context,
          'The mark could not be saved. A PDF can hold up to 500 marks.',
        );
      }
      return;
    }
    await delegate.clearTextSelection();
    if (mounted) setState(() => _hasSelection = false);
  }

  Future<void> _addPageNote() async {
    final notes = _notes;
    final reference = _reference;
    if (notes == null || reference == null) return;
    final text = await showTextPrompt(
      context,
      title: 'Note for page $_page',
      label: 'Your note',
      action: 'Save',
      maxLength: DocumentMark.maxNote,
      maxLines: 4,
    );
    if (text == null || text.trim().isEmpty || !mounted) return;
    try {
      await notes.add(reference, [
        DocumentMark(kind: MarkKind.note, page: _page, note: text.trim()),
      ]);
    } on Object {
      if (mounted) {
        showMessage(context, 'The note could not be saved.');
      }
    }
  }

  /// The Highlights and notes part of the Contents sheet.
  List<Widget> _notesSection(BuildContext sheet) {
    final notes = _notes!;
    final reference = _reference!;
    final marks = [...notes.marksFor(reference)]
      ..sort(
        (a, b) => a.page != b.page
            ? a.page.compareTo(b.page)
            : a.created.compareTo(b.created),
      );
    return [
      const Divider(),
      ListTile(
        title: Text(
          'Highlights and notes',
          style: Theme.of(sheet).textTheme.titleMedium,
        ),
        subtitle: const Text('Saved in PORTA only. The PDF is not changed.'),
      ),
      ListTile(
        leading: const Icon(Icons.note_add_outlined),
        title: Text('Add a note to page $_page'),
        onTap: () {
          Navigator.pop(sheet);
          unawaited(_addPageNote());
        },
      ),
      if (marks.isEmpty)
        const ListTile(
          title: Text('Select text in the PDF to highlight it or add a note.'),
        ),
      for (final mark in marks)
        ListTile(
          leading: Icon(switch (mark.kind) {
            MarkKind.highlight => Icons.format_color_fill,
            MarkKind.underline => Icons.format_underlined,
            MarkKind.strike => Icons.format_strikethrough,
            MarkKind.note => Icons.sticky_note_2_outlined,
          }),
          title: Text(
            mark.note.isNotEmpty
                ? mark.note
                : (mark.excerpt.isEmpty ? mark.kind.label : mark.excerpt),
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text('Page ${mark.page} · ${mark.kind.label}'),
          onTap: () {
            Navigator.pop(sheet);
            unawaited(_goToPage(mark.page));
          },
          trailing: IconButton(
            tooltip: 'Remove ${mark.kind.label.toLowerCase()}',
            icon: const Icon(Icons.delete_outline),
            onPressed: () async {
              Navigator.pop(sheet);
              await notes.remove(reference, mark);
              if (mounted) setState(() {});
            },
          ),
        ),
      if (marks.isNotEmpty)
        ListTile(
          leading: const Icon(Icons.copy_all_outlined),
          title: const Text('Copy all notes'),
          onTap: () async {
            Navigator.pop(sheet);
            await Clipboard.setData(ClipboardData(text: _notesAsText(marks)));
            if (mounted) {
              showMessage(context, 'Notes copied.');
            }
          },
        ),
    ];
  }

  String _notesAsText(List<DocumentMark> marks) => [
    for (final mark in marks)
      'Page ${mark.page} · ${mark.kind.label}'
          '${mark.excerpt.isEmpty ? '' : ': "${mark.excerpt}"'}'
          '${mark.note.isEmpty ? '' : '\n${mark.note}'}',
  ].join('\n\n');

  void _setTone(PageTone tone) {
    setState(() => _tone = tone);
    unawaited(_store?.setPageTone(tone).catchError((Object _) {}));
  }

  void _setHorizontal(bool horizontal) {
    setState(() => _horizontal = horizontal);
    unawaited(_store?.setPagesHorizontal(horizontal).catchError((Object _) {}));
  }

  void _setPaging(PagingMode paging) {
    setState(() => _paging = paging);
    unawaited(_store?.setPaging('pdf', paging).catchError((Object _) {}));
  }

  void _showReadingOptions() => showPdfReadingOptions(
    context,
    tone: _tone,
    horizontal: _horizontal,
    paging: _paging,
    onTone: _setTone,
    onHorizontal: _setHorizontal,
    onPaging: _setPaging,
    onReader: _controller.isReady ? _openReader : null,
  );

  void _openReader() {
    final document = _controller.document;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PdfReaderScreen(document: document, startPage: _page),
      ),
    );
  }

  void _showPages() {
    final document = _documentRef?.document;
    if (document == null) return;
    unawaited(
      showPdfPagesGrid(
        context,
        document: document,
        current: _page,
        onPage: (page) => unawaited(_goToPage(page)),
        onEdit: _editablePath == null ? null : _editPages,
      ),
    );
  }

  /// Print and the PDF tools, the same as in the file menus. Only what can be
  /// done with this file is offered.
  Future<void> _more(String value) async {
    final reference = _reference;
    final name = widget.file.details.name;
    switch (value) {
      case 'in':
        unawaited(_controller.zoomUp());
      case 'out':
        unawaited(_controller.zoomDown());
      case 'width':
        _fit(width: true);
      case 'page':
        _fit(width: false);
      case 'goto':
        await _jumpToPage();
      case 'info':
        await showFileInformation(context, widget.file.details, format: 'PDF');
      case 'print':
        if (reference == null) return;
        await runPrint(context, reference, name: name, extension: 'pdf');
      case 'tools':
        final file = _toolsFile;
        if (file == null) return;
        final documents = DocumentScope.read(context);
        await showPdfTools(
          context,
          reference: file,
          name: name,
          onChanged: () => unawaited(documents?.filesChanged()),
        );
    }
  }

  /// The plain file the PDF tools work on: the file's own address when it
  /// has one (a PDF opened from the lists), else its local path. Null for a
  /// document handed over by the system picker.
  Uri? get _toolsFile {
    final reference = _reference;
    if (reference != null && FileOperations.canModify(reference)) {
      return reference;
    }
    final path = _editablePath;
    return path == null ? null : Uri.file(path);
  }

  /// The path new PDFs are saved beside, or null when the PDF did not come
  /// from a plain file (for example the system picker).
  String? get _editablePath {
    final access = widget.file.access;
    return access is LocalFileAccess &&
            FileOperations.canModify(Uri.file(access.path))
        ? access.path
        : null;
  }

  /// Saves the chosen pages as a new PDF beside this one and says what was
  /// done. The original is never changed.
  Future<(String, Uri?)> _editPages(
    PdfPageAction action,
    List<int> pages,
  ) async {
    final path = _editablePath;
    final total = _documentRef?.document.pages.length ?? 0;
    if (path == null || pages.isEmpty) return ('Nothing was saved.', null);
    final stem = widget.file.details.name.replaceFirst(
      RegExp(r'\.pdf$', caseSensitive: false),
      '',
    );
    final range = PdfPageTools.describePages(pages);
    final (choices, name) = switch (action) {
      PdfPageAction.extract => (
        [for (final page in pages) PdfPageChoice(path, page)],
        '$stem ($range).pdf',
      ),
      PdfPageAction.rotate => (
        [
          for (var page = 1; page <= total; page++)
            PdfPageChoice(
              path,
              page,
              quarterTurns: pages.contains(page) ? 1 : 0,
            ),
        ],
        '$stem (rotated $range).pdf',
      ),
      PdfPageAction.delete => (
        [
          for (var page = 1; page <= total; page++)
            if (!pages.contains(page)) PdfPageChoice(path, page),
        ],
        '$stem (without $range).pdf',
      ),
    };
    try {
      final bytes = await PdfPageTools.build(choices);
      final saved = await FileOperations.saveNewNextTo(
        Uri.file(path),
        name,
        bytes,
      );
      return ('Saved as ${saved.pathSegments.last}', saved);
    } on PdfToolException catch (error) {
      return (error.message, null);
    } on FileOperationException catch (error) {
      return (error.message, null);
    }
  }

  void _fit({required bool width}) {
    if (!_controller.isReady) return;
    final matrix = width
        ? _controller.calcMatrixFitWidthForPage(pageNumber: _page)
        : _controller.calcMatrixForFit(pageNumber: _page);
    unawaited(_controller.goTo(matrix));
  }

  Future<void> _goToPage(int page) async {
    if (_controller.isReady) await _controller.goToPage(pageNumber: page);
  }

  void _toggleSearch() {
    setState(() => _searchOpen = !_searchOpen);
    if (_searchOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _searchOpen) _searchFocus.requestFocus();
      });
    } else {
      _searcher.startTextSearch('');
    }
  }

  @override
  void dispose() {
    _tracker?.close();
    _searcher.dispose();
    _searchFocus.dispose();
    unawaited(_release(_documentRef?.document, _lease));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ref = _documentRef;
    final total = ref?.document.pages.length ?? 0;
    final colors = Theme.of(context).colorScheme;
    final marking = _hasSelection && _canMark;
    return PopScope(
      // Back closes the search, not the document.
      canPop: !_searchOpen,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _toggleSearch();
      },
      child: Scaffold(
        body: ReaderShell(
          pinned: !_ready || _failure != null || _searchOpen || _hasSelection,
          badge: _ready ? '$_page / $total' : null,
          top: ViewerAppBar(
            file: widget.file.details,
            format: 'PDF',
            showInfo: false,
            actions: [
              if (_ready && _allowsText)
                IconButton(
                  tooltip: _searchOpen ? 'Close PDF search' : 'Search PDF',
                  onPressed: _toggleSearch,
                  icon: Icon(_searchOpen ? Icons.close : Icons.search),
                ),
              _menu(),
            ],
          ),
          under: _searchOpen
              ? _buildSearch()
              : _ready && !_allowsText
              ? const Padding(
                  padding: EdgeInsets.all(8),
                  child: Text(
                    'Protected PDF. Text search and selection are unavailable.',
                  ),
                )
              : null,
          bottom: !_ready
              ? null
              : marking
              ? _markBar()
              // Searching needs the room, above all in landscape.
              : _searchOpen
              ? null
              : _bottomBar(total),
          rest: _ready
              ? LinearProgressIndicator(
                  minHeight: 3,
                  value: total > 0 ? _page / total : 0,
                  semanticsLabel: 'Reading progress',
                )
              : null,
          body: (context, bars) => switch ((ref, _failure)) {
            (_, final error?) => ViewerStatus.error(error),
            (final ref?, _) => ExcludeSemantics(
              excluding: !_allowsText,
              child: PdfViewer(
                ref,
                controller: _controller,
                params: PdfViewerParams(
                  backgroundColor: _tone.background(colors),
                  pageImageColorFilter: _tone.filter,
                  layoutStrategy: _horizontal
                      ? const SequentialPagesLayout(
                          scrollDirection: Axis.horizontal,
                          fitMode: PdfFitMode.fit,
                        )
                      : LeadPagesLayout(
                          // A find field comes and goes: it gets no room.
                          _lead = _searchOpen
                              ? _lead
                              : math.max(_lead, bars.top),
                        ),
                  paging: _horizontal || _paging == PagingMode.page
                      ? const PdfPaging()
                      : null,
                  annotationRenderingMode:
                      PdfAnnotationRenderingMode.annotation,
                  textSelectionParams: PdfTextSelectionParams(
                    enabled: _allowsText,
                    onTextSelectionChange: _selectionChanged,
                  ),
                  linkHandlerParams: null,
                  onViewerReady: _viewReady,
                  onPageChanged: _changePage,
                  maxImageBytesCachedOnMemory: 48 * 1024 * 1024,
                  pagePaintCallbacks: _allowsText
                      ? [
                          _searcher.pageTextMatchPaintCallback,
                          (canvas, pageRect, page) =>
                              _paintMarks(canvas, pageRect, page),
                        ]
                      : null,
                  errorBannerBuilder: (_, _, _, _) => const Center(
                    child: Text('PORTA could not display this PDF.'),
                  ),
                ),
              ),
            ),
            _ => const ViewerStatus.loading('Opening PDF…'),
          },
        ),
      ),
    );
  }

  Widget _menu() => PopupMenuButton<String>(
    tooltip: 'More options',
    onSelected: _more,
    itemBuilder: (_) => [
      if (_ready) ...const [
        PopupMenuItem(value: 'in', child: Text('Zoom in')),
        PopupMenuItem(value: 'out', child: Text('Zoom out')),
        PopupMenuItem(value: 'width', child: Text('Fit to width')),
        PopupMenuItem(value: 'page', child: Text('Fit to page')),
        PopupMenuItem(value: 'goto', child: Text('Go to page…')),
      ],
      if (_ready && canPrintFiles && _reference != null)
        const PopupMenuItem(value: 'print', child: Text('Print')),
      if (_ready && _toolsFile != null)
        const PopupMenuItem(value: 'tools', child: Text('PDF tools…')),
      const PopupMenuItem(value: 'info', child: Text('File information')),
    ],
  );

  /// A thin line to move through the pages, and one row of actions, so the
  /// bar takes as little of the page as it can.
  Widget _bottomBar(int total) => LayoutBuilder(
    builder: (context, constraints) {
      Widget arrow(String tooltip, IconData icon, int? page) => IconButton(
        tooltip: tooltip,
        padding: EdgeInsets.zero,
        visualDensity: VisualDensity.compact,
        constraints: const BoxConstraints(minWidth: 40, minHeight: 32),
        onPressed: page == null ? null : () => _goToPage(page),
        icon: Icon(icon, size: 22),
      );
      final slider = SizedBox(
        height: 32,
        child: Row(
          children: [
            arrow(
              'Previous page',
              Icons.chevron_left,
              _page > 1 ? _page - 1 : null,
            ),
            Expanded(
              child: total > 1
                  ? SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        trackHeight: 2,
                        thumbShape: const RoundSliderThumbShape(
                          enabledThumbRadius: 6,
                        ),
                        overlayShape: const RoundSliderOverlayShape(
                          overlayRadius: 14,
                        ),
                        tickMarkShape: SliderTickMarkShape.noTickMark,
                      ),
                      child: Slider(
                        value: (_dragPage ?? _page.toDouble()).clamp(
                          1,
                          total.toDouble(),
                        ),
                        min: 1,
                        max: total.toDouble(),
                        divisions: total - 1,
                        label: '${(_dragPage ?? _page).round()}',
                        semanticFormatterCallback: (value) =>
                            'Page ${value.round()} of $total',
                        onChanged: (value) => setState(() => _dragPage = value),
                        onChangeEnd: (value) {
                          setState(() => _dragPage = null);
                          unawaited(_goToPage(value.round()));
                        },
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
            arrow(
              'Next page',
              Icons.chevron_right,
              _page < total ? _page + 1 : null,
            ),
          ],
        ),
      );
      final actions = [
        TextButton(
          style: TextButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 4),
          ),
          onPressed: total > 1 ? _jumpToPage : null,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text('Page $_page of $total'),
          ),
        ),
        ReaderAction(
          icon: Icons.grid_view,
          label: 'Pages',
          tooltip: 'Page thumbnails',
          onPressed: _showPages,
        ),
        ReaderAction(
          icon: Icons.toc,
          label: 'Contents',
          tooltip: 'Contents and bookmarks',
          onPressed: _showContents,
        ),
        ReaderAction(
          icon: Icons.tune,
          label: 'View',
          tooltip: 'Reading options',
          onPressed: _showReadingOptions,
        ),
        if (_tracker != null)
          ReaderAction(
            icon: _bookmarked ? Icons.bookmark : Icons.bookmark_add_outlined,
            label: 'Bookmark',
            tooltip: _bookmarked ? 'Remove bookmark' : 'Bookmark this page',
            selected: _bookmarked,
            onPressed: _toggleBookmark,
          ),
      ];
      return Padding(
        padding: const EdgeInsets.fromLTRB(4, 0, 4, 2),
        child: constraints.maxWidth < 640
            ? Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  slider,
                  Row(
                    children: [
                      for (final action in actions) Expanded(child: action),
                    ],
                  ),
                ],
              )
            : Row(
                children: [
                  Expanded(child: slider),
                  ...actions,
                ],
              ),
      );
    },
  );

  Widget _buildSearch() => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
    child: Column(
      children: [
        TextField(
          focusNode: _searchFocus,
          maxLength: 128,
          decoration: const InputDecoration(
            labelText: 'Find in PDF',
            counterText: '',
            prefixIcon: Icon(Icons.search),
          ),
          onChanged: (value) =>
              _searcher.startTextSearch(value.trim(), maxResults: 1000),
          onSubmitted: (_) {
            if (_searcher.matches.isNotEmpty) {
              unawaited(_searcher.goToNextMatch());
            }
          },
        ),
        ListenableBuilder(
          listenable: _searcher,
          builder: (context, _) {
            final count = _searcher.matches.length;
            final index = _searcher.currentIndex;
            return Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                IconButton(
                  tooltip: 'Previous match',
                  onPressed: count == 0 ? null : _searcher.goToPrevMatch,
                  icon: const Icon(Icons.keyboard_arrow_up),
                ),
                Text(
                  _searcher.isSearching
                      ? 'Searching…'
                      : count == 0
                      ? 'No matches'
                      : '${(index ?? 0) + 1} of $count${_searcher.isResultLimitReached ? '+' : ''}',
                ),
                IconButton(
                  tooltip: 'Next match',
                  onPressed: count == 0 ? null : _searcher.goToNextMatch,
                  icon: const Icon(Icons.keyboard_arrow_down),
                ),
              ],
            );
          },
        ),
      ],
    ),
  );
}
