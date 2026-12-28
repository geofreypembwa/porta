import 'dart:async';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart' show SystemChrome, SystemUiMode;
import 'package:material_ui/material_ui.dart';

import '../documents/data/document_store.dart';
import '../documents/document_services.dart';
import '../documents/presentation/reader_text.dart';

import '../documents/domain/document_item.dart';
import '../documents/reading_tracker.dart';
import '../../shared/reader_find.dart';
import '../viewers/reader_bottom_bar.dart';
import '../viewers/reader_shell.dart';
import '../viewers/reading_options.dart';
import '../viewers/viewer_chrome.dart';

import 'package:office_viewer/office_viewer.dart' as office;
import 'package:office_viewer_engine_dart/office_viewer_engine_dart.dart';

import '../files/file_details.dart';
import 'office_package.dart';
import 'office_text.dart';
import 'word_reader_view.dart';
import '../../shared/messages.dart';

// These are top-level so the closure sent to the isolate holds only the
// bytes. Inside a State method it would also hold the State, which cannot
// cross to another isolate.
Future<Map<int, String>> _readNotesInBackground(Uint8List bytes) =>
    Isolate.run(() => readSpeakerNotes(bytes));

Future<List<WordParagraph>> _readWordInBackground(Uint8List bytes) =>
    Isolate.run(() => readWordParagraphs(bytes));

class OfficeScreen extends StatefulWidget {
  const OfficeScreen({
    super.key,
    required this.file,
    required this.document,
    this.reference,
  });

  final FileDetails file;
  final OfficePackage document;
  final Uri? reference;

  @override
  State<OfficeScreen> createState() => _OfficeScreenState();
}

class _OfficeScreenState extends State<OfficeScreen> {
  static final _registry = office.OfficeEngineRegistry.instance
    ..register(
      DartOfficeEngine(
        limits: const ResourceLimits(
          maxCompressedBytes: officeMaxBytes,
          maxUncompressedBytes: 48 * 1024 * 1024,
          maxEntries: 1500,
          maxXmlDepth: 64,
          maxSlideShapes: 1200,
          maxTableCells: 10000,
        ),
      ),
    );

  late final _controller = office.OfficeDocumentController(
    registry: _registry,
    viewOptions: const office.OfficeViewOptions(maxZoom: 4, pagePadding: 8),
  );
  bool _fitSlide = true;
  DocumentStore? _store;
  int? _lastSizedSheet;
  ReadingTracker? _tracker;
  bool _resumeOffered = false;
  int? _lastTrackedPart;

  /// Word reader view: the text only, reflowed, at the reader's text size.
  bool _reader = false;
  List<WordParagraph>? _paragraphs;

  /// The reader view's find field is open.
  bool _finding = false;

  /// Find in the laid-out pages (Word and slides).
  bool _findOpen = false;
  String _searchTerm = '';
  List<office.SearchHit> _findHits = const [];
  int _findIndex = 0;

  /// Speaker notes by slide, read in the background once.
  Map<int, String> _notes = const {};

  /// Slideshow: full screen, one slide, tap zones, no toolbar.
  bool _presenting = false;
  bool _presentBar = false;
  bool _fitBeforePresenting = true;

  bool get _readerOn => _reader && widget.document.kind == OfficeKind.word;

  bool get _workbook => widget.document.kind == OfficeKind.workbook;

  String get _pagingType =>
      widget.document.kind == OfficeKind.presentation ? 'slides' : 'word';

  PagingMode get _paging => _store?.pagingFor(_pagingType) ?? PagingMode.page;

  PageTone get _tone => _store?.toneFor(_pagingType) ?? PageTone.original;

  /// Page tone filters the laid-out pages, like PDF pages.
  void _setTone(PageTone tone) {
    setState(() {});
    unawaited(_store?.setTone(_pagingType, tone).catchError((Object _) {}));
  }

  void _setFit(bool slide) {
    setState(() => _fitSlide = slide);
    _controller.setZoom(1);
  }

  /// Continuous paging for Word and slides; the workbook has no pages.
  void _applyPaging() {
    final continuous = !_workbook && _paging == PagingMode.continuous;
    final options = _controller.viewOptions;
    if (options.continuous != continuous) {
      _controller.setViewOptions(options.copyWith(continuous: continuous));
    }
  }

  void _onStoreChanged() {
    _applyPaging();
    if (mounted) setState(() {});
  }

  void _setPaging(PagingMode mode) {
    final store = _store;
    if (store == null) return;
    setState(() {});
    unawaited(store.setPaging(_pagingType, mode).catchError((Object _) {}));
    _applyPaging();
  }

  void _showReadingOptions() {
    final kind = widget.document.kind;
    final slides = kind == OfficeKind.presentation;
    showReaderOptions(
      context,
      paging: _paging,
      onPaging: _setPaging,
      fit: slides
          ? const [
              ReaderOption(true, 'Fit slide', Icons.fit_screen),
              ReaderOption(false, 'Fit width', Icons.swap_horiz),
            ]
          : null,
      fitValue: slides ? _fitSlide : null,
      onFit: slides ? _setFit : null,
      tone: _tone,
      onTone: _setTone,
      onReader: kind == OfficeKind.word ? _toggleReader : null,
    );
  }

  // Find in the laid-out pages -----------------------------------------------

  String get _findStatus {
    if (_searchTerm.isEmpty) return '';
    if (_findHits.isEmpty) return 'No matches';
    return '${_findIndex + 1} of ${_findHits.length}';
  }

  void _toggleFind() {
    if (_findOpen) {
      _closeFind();
      return;
    }
    setState(() {
      _findOpen = true;
      _searchTerm = '';
      _findHits = const [];
      _findIndex = 0;
    });
  }

  void _closeFind() {
    if (!_findOpen) return;
    setState(() {
      _findOpen = false;
      _searchTerm = '';
      _findHits = const [];
      _findIndex = 0;
    });
  }

  Future<void> _search(String query) async {
    final term = query.trim().toLowerCase();
    _searchTerm = term;
    if (term.isEmpty) {
      setState(() {
        _findHits = const [];
        _findIndex = 0;
      });
      return;
    }
    List<office.SearchHit> hits;
    try {
      hits = await _controller.handle?.search(term) ?? const [];
    } on Object {
      hits = const [];
    }
    if (!mounted || !_findOpen || _searchTerm != term) return;
    setState(() {
      _findHits = hits;
      _findIndex = 0;
    });
    if (hits.isNotEmpty) _showHit(0);
  }

  void _showHit(int index) {
    if (_findHits.isEmpty) return;
    final chosen = index % _findHits.length;
    final hit = _findHits[chosen];
    setState(() => _findIndex = chosen);
    if (hit.partIndex >= 0 && hit.partIndex < _controller.parts.length) {
      _controller.goToPart(hit.partIndex);
    }
  }

  Widget _findBar() => ReaderFindBar(
    status: _findStatus,
    onChanged: _search,
    onPrevious: _findHits.isEmpty
        ? null
        : () => _showHit(_findIndex - 1 + _findHits.length),
    onNext: _findHits.isEmpty ? null : () => _showHit(_findIndex + 1),
    onClose: _closeFind,
  );

  PositionUnit get _unit => widget.document.kind == OfficeKind.presentation
      ? PositionUnit.slide
      : PositionUnit.page;

  @override
  void initState() {
    super.initState();
    _store = DocumentScope.read(context)?.store;
    _store?.addListener(_onStoreChanged);
    _tracker = ReadingTracker.ofReference(
      context,
      widget.reference,
      widget.file,
    );
    _applyPaging();
    _controller.addListener(_onControllerChanged);
    if (widget.document.kind == OfficeKind.presentation) {
      final bytes = widget.document.bytes;
      unawaited(
        _readNotesInBackground(bytes).then((notes) {
          if (mounted) setState(() => _notes = notes);
        }, onError: (Object _) {}),
      );
    }
    // Use a neutral synthetic filename. The engine logs its source name.
    final extension = widget.document.kind.label.toLowerCase();
    _controller.load(
      office.DocumentSource.bytes(
        widget.document.bytes,
        fileName: 'document.$extension',
      ),
      options: const office.OpenOptions(maxBytes: officeMaxBytes),
    );
  }

  @override
  void dispose() {
    if (_presenting) {
      unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    }
    _store?.removeListener(_onStoreChanged);
    _controller.removeListener(_onControllerChanged);
    _tracker?.close();
    _controller.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    if (_controller.state != office.OfficeLoadState.ready ||
        widget.document.kind == OfficeKind.workbook ||
        _controller.parts.isEmpty) {
      return;
    }
    if (!_resumeOffered) {
      _resumeOffered = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _tracker?.offerResume(context, (position) {
          if ((position.unit == PositionUnit.page ||
                  position.unit == PositionUnit.slide) &&
              position.index >= 0 &&
              position.index < _controller.parts.length) {
            _lastTrackedPart = position.index;
            _controller.goToPart(position.index);
          }
        });
      });
    }
    final part = _controller.currentPart;
    if (part != _lastTrackedPart) {
      _lastTrackedPart = part;
      _tracker?.update(_unit, part, total: _controller.parts.length);
    }
  }

  bool get _bookmarked {
    final tracker = _tracker;
    if (tracker == null) return false;
    final unit = _unit;
    final index = _controller.currentPart;
    return tracker.store
        .bookmarks(tracker.reference)
        .any((b) => b.unit == unit && b.index == index);
  }

  Future<void> _toggleBookmark() async {
    final tracker = _tracker;
    if (tracker == null) return;
    final unit = _unit;
    final index = _controller.currentPart;
    final labelPrefix = unit == PositionUnit.slide ? 'Slide' : 'Page';
    final existing = tracker.store
        .bookmarks(tracker.reference)
        .where((b) => b.unit == unit && b.index == index)
        .firstOrNull;
    try {
      if (existing != null) {
        await tracker.store.removeBookmark(tracker.reference, existing);
      } else {
        await tracker.store.addBookmark(
          tracker.reference,
          DocumentBookmark(
            unit: unit,
            index: index,
            label: '$labelPrefix ${index + 1}',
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

  void _showFormulas(List<OfficeFormula> formulas) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Formula results'),
        content: SizedBox(
          width: 460,
          child: formulas.isEmpty
              ? const Text('This worksheet contains no formulas.')
              : ListView.separated(
                  shrinkWrap: true,
                  itemCount: formulas.length,
                  separatorBuilder: (context, index) => const Divider(),
                  itemBuilder: (context, index) {
                    final formula = formulas[index];
                    final expression = formula.expression.isEmpty
                        ? 'Shared formula'
                        : '=${formula.expression}';
                    final saved = formula.savedValue;
                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: SelectableText('${formula.cell}  $expression'),
                      subtitle: SelectableText(
                        saved == null
                            ? 'No saved result'
                            : 'Saved result: $saved',
                      ),
                    );
                  },
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final content = ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        return switch (_controller.state) {
          office.OfficeLoadState.idle || office.OfficeLoadState.loading =>
            const ViewerStatus.loading('Loading Office preview…'),
          office.OfficeLoadState.failed => ViewerStatus.error(
            switch (_controller.error) {
              office.PasswordRequiredError() =>
                'Password-protected Office files cannot be previewed.',
              office.ResourceLimitError() => OfficeIssue.tooLarge.message,
              _ => 'The Office preview engine couldn’t render this document. It may use unsupported content.',
            },
          ),
          office.OfficeLoadState.ready =>
            _controller.parts.isEmpty
                ? ViewerStatus.error(
                    'This Office document has no pages to display.',
                  )
                : _presenting
                ? _presentation(context)
                : const SizedBox.shrink(),
        };
      },
    );
    return PopScope(
      canPop: !_presenting && !_findOpen,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_findOpen) {
          _closeFind();
        } else if (_presenting) {
          _stopPresenting();
        }
      },
      child: Scaffold(
        body: _presenting
            ? content
            : ListenableBuilder(
                listenable: _controller,
                builder: (context, _) => _reading(context, content),
              ),
      ),
    );
  }

  Widget _reading(BuildContext context, Widget content) {
    final ready =
        _controller.state == office.OfficeLoadState.ready &&
        _controller.parts.isNotEmpty;
    final slides = widget.document.kind == OfficeKind.presentation;
    final workbook = widget.document.kind == OfficeKind.workbook;
    return ReaderShell(
      pinned: !ready || _finding || _findOpen,
      badge: !ready || workbook || _readerOn
          ? null
          : '${_controller.currentPart + 1} / ${_controller.parts.length}',
      top: ViewerAppBar(
        file: widget.file,
        format: widget.document.kind.label,
        showInfo: false,
        actions: [
          if (ready && !workbook && !_readerOn)
            IconButton(
              tooltip: _findOpen ? 'Close search' : 'Search document',
              onPressed: _toggleFind,
              icon: Icon(_findOpen ? Icons.close : Icons.search),
            ),
          _menu(ready),
        ],
      ),
      // The notices are about the original layout. Under the reader they
      // would also hide its find and contents buttons.
      under: ready && !_readerOn
          ? _findOpen
                ? _findBar()
                : _notices(context)
          : null,
      bottom: ready ? _bottomBar(context) : null,
      body: (context, bars) => !ready
          ? content
          : _readerOn
          ? _wordReader(bars.top)
          : _toned(_viewArea(workbook: workbook, slides: slides), workbook),
    );
  }

  Widget _menu(bool ready) {
    final slides = widget.document.kind == OfficeKind.presentation;
    return PopupMenuButton<String>(
      tooltip: 'More options',
      onSelected: (value) {
        switch (value) {
          case 'out':
            _controller.setZoom(_controller.zoom / 1.25);
          case 'in':
            _controller.setZoom(_controller.zoom * 1.25);
          case 'fit':
            if (slides) setState(() => _fitSlide = true);
            _controller.setZoom(1);
          case 'width':
            setState(() => _fitSlide = false);
            _controller.setZoom(1);
          case 'info':
            unawaited(
              showFileInformation(
                context,
                widget.file,
                format: widget.document.kind.label,
              ),
            );
        }
      },
      itemBuilder: (_) => [
        if (ready && !_readerOn) ...[
          PopupMenuItem(
            value: 'in',
            enabled: _controller.zoom < _controller.maxZoom,
            child: const Text('Zoom in'),
          ),
          PopupMenuItem(
            value: 'out',
            enabled: _controller.zoom > _controller.minZoom,
            child: const Text('Zoom out'),
          ),
          PopupMenuItem(
            value: 'fit',
            child: Text(slides ? 'Fit slide' : 'Fit to width'),
          ),
          if (slides)
            const PopupMenuItem(value: 'width', child: Text('Fit to width')),
        ],
        const PopupMenuItem(value: 'info', child: Text('File information')),
      ],
    );
  }

  /// What the preview leaves out, said under the top bar.
  Widget _notices(BuildContext context) {
    final kind = widget.document.kind;
    final workbook = kind == OfficeKind.workbook;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
      child: Column(
        children: [
          if (widget.document.omittedImages > 0)
            Semantics(
              liveRegion: true,
              child: Text(
                'Some images were omitted from this preview.',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          if (widget.document.omittedObjects > 0)
            Text(
              widget.document.omittedObjects == 1
                  ? '1 embedded object or media file (such as chart data or a video) is not shown.'
                  : '${widget.document.omittedObjects} embedded objects or media files (such as chart data or videos) are not shown.',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          if (widget.document.omittedFonts)
            Text(
              'Fonts embedded in this document are not used. Text uses fonts on this device.',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          if (widget.document.omittedWorkbookDrawings)
            const Text(
              'Charts and worksheet drawings are hidden. Cell data remains available.',
              textAlign: TextAlign.center,
            ),
          Text(
            workbook
                ? 'Spreadsheet preview · Formulas show saved results only'
                : '${kind.label} preview · Layout may differ from the original',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.labelSmall,
          ),
        ],
      ),
    );
  }

  Widget _bottomBar(BuildContext context) {
    final kind = widget.document.kind;
    final index = _controller.currentPart;
    final parts = _controller.parts;
    final workbook = kind == OfficeKind.workbook;
    final slides = kind == OfficeKind.presentation;
    final pageLabel = slides ? 'slide' : 'page';
    if (_readerOn) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 6),
        child: Wrap(
          spacing: 4,
          alignment: WrapAlignment.spaceEvenly,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            const ReaderSizeControls(),
            ReaderAction(
              icon: Icons.description_outlined,
              label: 'Original',
              tooltip: 'Original layout',
              onPressed: _toggleReader,
            ),
          ],
        ),
      );
    }
    if (workbook) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 6),
        child: Wrap(
          spacing: 4,
          alignment: WrapAlignment.spaceEvenly,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            TextButton.icon(
              icon: const Icon(Icons.grid_on_outlined),
              label: Text(
                parts[index].name ?? 'Worksheet ${index + 1}',
                overflow: TextOverflow.ellipsis,
              ),
              onPressed: () => _choosePart(workbook: true),
            ),
            ReaderAction(
              icon: Icons.calculate_outlined,
              label: 'Formulas',
              tooltip: 'Formula results',
              onPressed: () => _showFormulas(
                widget.document.formulas[parts[index].name] ?? [],
              ),
            ),
          ],
        ),
      );
    }
    return ReaderBottomBar(
      page: index + 1,
      total: parts.length,
      pageName: slides ? 'Slide' : 'Page',
      onGoTo: (page) => _controller.goToPart(page - 1),
      onLabel: () => _choosePart(workbook: false),
      actions: [
        ReaderAction(
          icon: Icons.grid_view,
          label: slides ? 'Slides' : 'Pages',
          tooltip: 'Go to $pageLabel',
          onPressed: () => _choosePart(workbook: false),
        ),
        ReaderAction(
          icon: Icons.tune,
          label: 'View',
          tooltip: 'Reading options',
          onPressed: _showReadingOptions,
        ),
        if (_tracker != null)
          ReaderAction(
            icon: _bookmarked ? Icons.bookmark : Icons.bookmark_border,
            label: 'Bookmark',
            tooltip: _bookmarked
                ? 'Remove bookmark'
                : 'Bookmark this $pageLabel',
            selected: _bookmarked,
            onPressed: _toggleBookmark,
          ),
        if (kind == OfficeKind.word)
          ReaderAction(
            icon: Icons.chrome_reader_mode_outlined,
            label: 'Reader',
            tooltip: 'Reader view',
            onPressed: _toggleReader,
          ),
        if (slides) ...[
          ReaderAction(
            icon: Icons.slideshow,
            label: 'Present',
            tooltip: 'Present',
            onPressed: _present,
          ),
          if (_notes.containsKey(index))
            ReaderAction(
              icon: Icons.speaker_notes_outlined,
              label: 'Notes',
              tooltip: 'Speaker notes',
              onPressed: _showNotes,
            ),
        ],
      ],
    );
  }

  /// Draws the pages through the chosen page tone. The workbook keeps its
  /// own sheet colours.
  Widget _toned(Widget view, bool workbook) {
    final filter = _tone.filter;
    if (workbook || filter == null) return view;
    return ColoredBox(
      color: _tone.background(Theme.of(context).colorScheme),
      child: ColorFiltered(colorFilter: filter, child: view),
    );
  }

  Widget _viewArea({
    required bool workbook,
    required bool slides,
    bool? continuous,
  }) {
    final parts = _controller.parts;
    final index = _controller.currentPart;
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = parts[index].size;
        if (workbook && _lastSizedSheet != index) {
          _lastSizedSheet = index;
          final contentWidth = math.max(1.0, constraints.maxWidth - 16);
          final readableZoom = (size.width / contentWidth).clamp(
            _controller.minZoom,
            _controller.maxZoom,
          );
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && _controller.currentPart == index) {
              _controller.setZoom(readableZoom);
            }
          });
        }
        final width = slides && _fitSlide && size.height > 0
            ? math.min(
                constraints.maxWidth,
                math.max(
                  32.0,
                  (constraints.maxHeight - 24) * size.width / size.height + 16,
                ),
              )
            : workbook
            ? constraints.maxWidth
            : math.min(constraints.maxWidth, 860.0);
        final fitSlide =
            slides &&
            _fitSlide &&
            _controller.zoom == 1 &&
            size.width > 0 &&
            size.height > 0;
        final height = fitSlide
            ? math.min(
                constraints.maxHeight,
                (width - 16) * size.height / size.width + 16,
              )
            : constraints.maxHeight;
        return Align(
          alignment: fitSlide ? Alignment.center : Alignment.topCenter,
          child: SizedBox(
            width: width,
            height: height,
            child: office.OfficeDocumentView(
              controller: _controller,
              continuous: continuous,
            ),
          ),
        );
      },
    );
  }

  // Reader view (Word) ------------------------------------------------------

  Future<void> _toggleReader() async {
    if (_reader) {
      setState(() => _reader = false);
      return;
    }
    _closeFind();
    setState(() => _reader = true);
    if (_paragraphs != null) return;
    final bytes = widget.document.bytes;
    List<WordParagraph> paragraphs;
    try {
      paragraphs = await _readWordInBackground(bytes);
    } on Object {
      paragraphs = const [];
    }
    if (mounted) setState(() => _paragraphs = paragraphs);
  }

  Widget _wordReader(double topInset) => WordReaderView(
    paragraphs: _paragraphs,
    topInset: topInset,
    onFinding: (finding) {
      if (mounted) setState(() => _finding = finding);
    },
  );

  // Slideshow and speaker notes ----------------------------------------------

  Future<void> _present() async {
    _fitBeforePresenting = _fitSlide;
    _fitSlide = true;
    _controller.setZoom(1);
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    if (mounted) {
      setState(() {
        _presenting = true;
        _presentBar = false;
      });
    }
  }

  void _stopPresenting() {
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    setState(() {
      _presenting = false;
      _fitSlide = _fitBeforePresenting;
    });
  }

  void _stepSlide(int by) {
    final next = _controller.currentPart + by;
    if (next >= 0 && next < _controller.parts.length) {
      _controller.goToPart(next);
    }
  }

  Widget _presentation(BuildContext context) {
    final index = _controller.currentPart;
    final total = _controller.parts.length;
    Widget zone(String label, VoidCallback onTap, int flex) => Expanded(
      flex: flex,
      child: Semantics(
        button: true,
        label: label,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: const SizedBox.expand(),
        ),
      ),
    );
    return ColoredBox(
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          IgnorePointer(
            child: _viewArea(workbook: false, slides: true, continuous: false),
          ),
          GestureDetector(
            behavior: HitTestBehavior.translucent,
            onHorizontalDragEnd: (details) {
              final velocity = details.primaryVelocity ?? 0;
              if (velocity < -200) _stepSlide(1);
              if (velocity > 200) _stepSlide(-1);
            },
            child: Row(
              children: [
                zone('Previous slide', () => _stepSlide(-1), 3),
                zone(
                  'Show or hide controls',
                  () => setState(() => _presentBar = !_presentBar),
                  4,
                ),
                zone('Next slide', () => _stepSlide(1), 3),
              ],
            ),
          ),
          if (_presentBar)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: Material(
                color: Colors.black87,
                child: SafeArea(
                  bottom: false,
                  child: IconTheme(
                    data: const IconThemeData(color: Colors.white),
                    child: Row(
                      children: [
                        IconButton(
                          tooltip: 'Exit slideshow',
                          icon: const Icon(Icons.close),
                          onPressed: _stopPresenting,
                        ),
                        Expanded(
                          child: Text(
                            'Slide ${index + 1} of $total',
                            style: const TextStyle(color: Colors.white),
                          ),
                        ),
                        if (_notes.containsKey(index))
                          IconButton(
                            tooltip: 'Speaker notes',
                            icon: const Icon(Icons.speaker_notes_outlined),
                            onPressed: _showNotes,
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  void _showNotes() {
    final index = _controller.currentPart;
    final text = _notes[index];
    if (text == null) return;
    final store = DocumentScope.read(context)?.store;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheet) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.5,
        maxChildSize: 0.9,
        builder: (context, scroll) => ListView(
          controller: scroll,
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
          children: [
            Text(
              'Speaker notes · Slide ${index + 1}',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 12),
            SelectableText(
              text,
              style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                fontSize:
                    (Theme.of(context).textTheme.bodyLarge?.fontSize ?? 16) *
                    (store?.readerScale ?? 1),
                height: 1.5,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _choosePart({required bool workbook}) async {
    final parts = _controller.parts;
    final tracker = _tracker;
    final bookmarks = (!workbook && tracker != null)
        ? tracker.store.bookmarks(tracker.reference)
        : const <DocumentBookmark>[];
    final index = await showDialog<int>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(workbook ? 'Choose worksheet' : 'Go to page or slide'),
        children: [
          if (bookmarks.isNotEmpty) ...[
            const Padding(
              padding: EdgeInsets.fromLTRB(24, 4, 24, 4),
              child: Text(
                'Bookmarks',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
            for (final bookmark in bookmarks)
              SimpleDialogOption(
                onPressed: () => Navigator.of(context).pop(bookmark.index),
                child: Row(
                  children: [
                    const Icon(Icons.bookmark, size: 18),
                    const SizedBox(width: 8),
                    Expanded(child: Text(bookmark.label)),
                  ],
                ),
              ),
            const Divider(),
          ],
          for (final part in parts)
            SimpleDialogOption(
              onPressed: () => Navigator.of(context).pop(part.index),
              child: Text(part.name ?? '${part.index + 1}'),
            ),
        ],
      ),
    );
    if (mounted && index != null && index >= 0 && index < parts.length) {
      _controller.goToPart(index);
    }
  }
}
