import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../viewers/viewer_chrome.dart';

import 'package:pdfrx/pdfrx.dart';

import '../../shared/text_prompt_dialog.dart';
import '../documents/domain/document_item.dart';
import '../documents/reading_tracker.dart';
import '../files/file_access.dart';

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
  bool _passwordRequested = false;
  ReadingTracker? _tracker;
  bool _resumeOffered = false;
  Future<List<PdfOutlineNode>>? _outline;

  bool get _allowsText => _documentRef?.document.permissions == null;

  @override
  void initState() {
    super.initState();
    _tracker = ReadingTracker.of(context, widget.file);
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
            ? 'This PDF exceeds the 256 MiB limit for Android documents.'
            : 'Porta could not read the selected PDF.',
      );
    } on PdfPasswordException {
      _showError('The PDF stayed locked. Open it again to enter the password.');
    } on PdfException {
      _showError(
        'Porta could not read this PDF. It may be damaged or use an unsupported security method.',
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
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text('Enter a page number from 1 to $total.')),
      );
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
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content: Text('The bookmark could not be saved.')),
        );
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
              ],
            );
          },
        ),
      ),
    );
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
    if (!_searchOpen) _searcher.startTextSearch('');
  }

  @override
  void dispose() {
    _tracker?.close();
    _searcher.dispose();
    unawaited(_release(_documentRef?.document, _lease));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ref = _documentRef;
    final total = ref?.document.pages.length ?? 0;
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: ViewerAppBar(
        file: widget.file.details,
        format: 'PDF',
        actions: [
          if (_ready && _tracker != null)
            IconButton(
              tooltip: _bookmarked ? 'Remove bookmark' : 'Bookmark this page',
              onPressed: _toggleBookmark,
              icon: Icon(
                _bookmarked ? Icons.bookmark : Icons.bookmark_add_outlined,
              ),
            ),
          if (_ready)
            IconButton(
              tooltip: 'Contents and bookmarks',
              onPressed: _showContents,
              icon: const Icon(Icons.toc),
            ),
          if (_ready && _allowsText)
            IconButton(
              tooltip: _searchOpen ? 'Close PDF search' : 'Search PDF',
              onPressed: _toggleSearch,
              icon: Icon(_searchOpen ? Icons.close : Icons.search),
            ),
        ],
      ),
      body: SafeArea(
        child: switch ((ref, _failure)) {
          (_, final error?) => ViewerStatus.error(error),
          (final ref?, _) => Column(
            children: [
              if (_searchOpen) _buildSearch(),
              if (_ready)
                Wrap(
                  alignment: WrapAlignment.center,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    IconButton(
                      tooltip: 'Previous page',
                      onPressed: _page > 1 ? () => _goToPage(_page - 1) : null,
                      icon: const Icon(Icons.chevron_left),
                    ),
                    TextButton(
                      onPressed: total > 1 ? _jumpToPage : null,
                      child: Text('Page $_page of $total'),
                    ),
                    IconButton(
                      tooltip: 'Next page',
                      onPressed: _page < total
                          ? () => _goToPage(_page + 1)
                          : null,
                      icon: const Icon(Icons.chevron_right),
                    ),
                    IconButton(
                      tooltip: 'Zoom out',
                      onPressed: _controller.zoomDown,
                      icon: const Icon(Icons.remove),
                    ),
                    IconButton(
                      tooltip: 'Zoom in',
                      onPressed: _controller.zoomUp,
                      icon: const Icon(Icons.add),
                    ),
                    IconButton(
                      tooltip: 'Fit to width',
                      onPressed: () => _fit(width: true),
                      icon: const Icon(Icons.swap_horiz),
                    ),
                    IconButton(
                      tooltip: 'Fit to page',
                      onPressed: () => _fit(width: false),
                      icon: const Icon(Icons.fit_screen),
                    ),
                  ],
                ),
              if (_ready && !_allowsText)
                const Padding(
                  padding: EdgeInsets.all(8),
                  child: Text(
                    'Protected PDF. Text search and selection are unavailable.',
                  ),
                ),
              Expanded(
                child: ExcludeSemantics(
                  excluding: !_allowsText,
                  child: PdfViewer(
                    ref,
                    controller: _controller,
                    params: PdfViewerParams(
                      backgroundColor: colors.surfaceContainerHighest,
                      annotationRenderingMode:
                          PdfAnnotationRenderingMode.annotation,
                      textSelectionParams: PdfTextSelectionParams(
                        enabled: _allowsText,
                      ),
                      linkHandlerParams: null,
                      onViewerReady: _viewReady,
                      onPageChanged: _changePage,
                      maxImageBytesCachedOnMemory: 48 * 1024 * 1024,
                      pagePaintCallbacks: _allowsText
                          ? [_searcher.pageTextMatchPaintCallback]
                          : null,
                      errorBannerBuilder: (_, _, _, _) => const Center(
                        child: Text('Porta could not display this PDF.'),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          _ => const ViewerStatus.loading('Opening PDF…'),
        },
      ),
    );
  }

  Widget _buildSearch() => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
    child: Column(
      children: [
        TextField(
          autofocus: true,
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
