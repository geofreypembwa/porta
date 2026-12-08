import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../documents/domain/document_item.dart';
import '../documents/reading_tracker.dart';
import '../viewers/viewer_chrome.dart';

import 'package:office_viewer/office_viewer.dart' as office;
import 'package:office_viewer_engine_dart/office_viewer_engine_dart.dart';

import '../files/file_details.dart';
import 'office_package.dart';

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
  int? _lastSizedSheet;
  ReadingTracker? _tracker;
  bool _resumeOffered = false;
  int? _lastTrackedPart;

  PositionUnit get _unit => widget.document.kind == OfficeKind.presentation
      ? PositionUnit.slide
      : PositionUnit.page;

  @override
  void initState() {
    super.initState();
    _tracker = ReadingTracker.ofReference(
      context,
      widget.reference,
      widget.file,
    );
    _controller.addListener(_onControllerChanged);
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
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content: Text('The bookmark could not be saved.')),
        );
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
    return Scaffold(
      appBar: ViewerAppBar(
        file: widget.file,
        format: widget.document.kind.label,
      ),
      body: SafeArea(
        top: false,
        child: ListenableBuilder(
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
                    : _preview(context),
            };
          },
        ),
      ),
    );
  }

  Widget _preview(BuildContext context) {
    final kind = widget.document.kind;
    final index = _controller.currentPart;
    final parts = _controller.parts;
    final workbook = kind == OfficeKind.workbook;
    final slides = kind == OfficeKind.presentation;
    final pageLabel = slides ? 'slide' : 'page';
    final colors = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Material(
          color: colors.surfaceContainer,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
            child: Column(
              children: [
                Wrap(
                  spacing: 4,
                  alignment: WrapAlignment.center,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (workbook) ...[
                      TextButton.icon(
                        icon: const Icon(Icons.grid_on_outlined),
                        label: Text(
                          parts[index].name ?? 'Worksheet ${index + 1}',
                          overflow: TextOverflow.ellipsis,
                        ),
                        onPressed: () => _choosePart(workbook: true),
                      ),
                      IconButton(
                        tooltip: 'Formula results',
                        icon: const Icon(Icons.calculate_outlined),
                        onPressed: () => _showFormulas(
                          widget.document.formulas[parts[index].name] ?? [],
                        ),
                      ),
                    ] else ...[
                      IconButton(
                        tooltip: 'Previous $pageLabel',
                        onPressed: index > 0
                            ? () => _controller.goToPart(index - 1)
                            : null,
                        icon: const Icon(Icons.chevron_left),
                      ),
                      TextButton(
                        onPressed: parts.length > 1
                            ? () => _choosePart(workbook: false)
                            : null,
                        child: Text(
                          '${slides ? 'Slide' : 'Page'} ${index + 1} of ${parts.length}',
                        ),
                      ),
                      IconButton(
                        tooltip: 'Next $pageLabel',
                        onPressed: index + 1 < parts.length
                            ? () => _controller.goToPart(index + 1)
                            : null,
                        icon: const Icon(Icons.chevron_right),
                      ),
                    ],
                    IconButton(
                      tooltip: 'Zoom out',
                      icon: const Icon(Icons.zoom_out),
                      onPressed: _controller.zoom > _controller.minZoom
                          ? () => _controller.setZoom(_controller.zoom / 1.25)
                          : null,
                    ),
                    IconButton(
                      tooltip: 'Zoom in',
                      icon: const Icon(Icons.zoom_in),
                      onPressed: _controller.zoom < _controller.maxZoom
                          ? () => _controller.setZoom(_controller.zoom * 1.25)
                          : null,
                    ),
                    IconButton(
                      tooltip: slides ? 'Fit slide' : 'Fit to width',
                      icon: const Icon(Icons.fit_screen_outlined),
                      onPressed: () {
                        if (slides) setState(() => _fitSlide = true);
                        _controller.setZoom(1);
                      },
                    ),
                    if (slides)
                      IconButton(
                        tooltip: 'Fit to width',
                        icon: const Icon(Icons.width_wide_outlined),
                        onPressed: () {
                          setState(() => _fitSlide = false);
                          _controller.setZoom(1);
                        },
                      ),
                    if (!workbook && _tracker != null)
                      IconButton(
                        tooltip: _bookmarked
                            ? 'Remove bookmark'
                            : 'Bookmark this $pageLabel',
                        icon: Icon(
                          _bookmarked ? Icons.bookmark : Icons.bookmark_border,
                        ),
                        onPressed: _toggleBookmark,
                      ),
                  ],
                ),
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
          ),
        ),
        Expanded(
          child: LayoutBuilder(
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
                        (constraints.maxHeight - 24) *
                                size.width /
                                size.height +
                            16,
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
                  child: office.OfficeDocumentView(controller: _controller),
                ),
              );
            },
          ),
        ),
      ],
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
