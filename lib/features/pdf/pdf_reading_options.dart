import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';

import '../documents/data/document_store.dart';
import '../files/saved_message.dart';
import '../viewers/reading_options.dart';

/// How a [PageTone] looks on screen. The tint is a colour filter over the
/// drawn pages, so the PDF, its text and search are exactly as before.
extension PageToneLook on PageTone {
  ColorFilter? get filter => switch (this) {
    PageTone.original => null,
    // White paper becomes a soft cream.
    PageTone.warm => const ColorFilter.matrix(<double>[
      1, 0, 0, 0, 0, //
      0, 0.93, 0, 0, 0, //
      0, 0, 0.74, 0, 0, //
      0, 0, 0, 1, 0, //
    ]),
    // White paper becomes light grey, which is calmer in a dim room.
    PageTone.dim => const ColorFilter.matrix(<double>[
      0.8, 0, 0, 0, 0, //
      0, 0.8, 0, 0, 0, //
      0, 0, 0.8, 0, 0, //
      0, 0, 0, 1, 0, //
    ]),
    // Light pages turn dark and dark text turns light.
    PageTone.night => const ColorFilter.matrix(<double>[
      -0.88, 0, 0, 0, 225, //
      0, -0.88, 0, 0, 225, //
      0, 0, -0.88, 0, 225, //
      0, 0, 0, 1, 0, //
    ]),
  };

  /// The colour behind and between pages, outside the filter.
  Color background(ColorScheme colors) => switch (this) {
    PageTone.original => colors.surfaceContainerHighest,
    PageTone.warm => const Color(0xFFD9CDB2),
    PageTone.dim => const Color(0xFF3A3A3A),
    PageTone.night => const Color(0xFF050505),
  };
}

/// The reading options sheet: paging, page tone and scroll direction.
/// Changes apply at once through [onPaging], [onTone] and [onHorizontal].
Future<void> showPdfReadingOptions(
  BuildContext context, {
  required PageTone tone,
  required bool horizontal,
  required PagingMode paging,
  required ValueChanged<PageTone> onTone,
  required ValueChanged<bool> onHorizontal,
  required ValueChanged<PagingMode> onPaging,
  VoidCallback? onReader,
}) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (sheet) {
      var currentTone = tone;
      var currentHorizontal = horizontal;
      var currentPaging = paging;
      return StatefulBuilder(
        builder: (context, setSheet) => SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Reading options',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 16),
                const Text('Paging'),
                const SizedBox(height: 8),
                PagingChoice(
                  paging: currentPaging,
                  onChanged: (mode) {
                    setSheet(() => currentPaging = mode);
                    onPaging(mode);
                  },
                ),
                const SizedBox(height: 16),
                const Text('Page tone'),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final option in PageTone.values)
                      ChoiceChip(
                        label: Text(option.label),
                        selected: currentTone == option,
                        onSelected: (_) {
                          setSheet(() => currentTone = option);
                          onTone(option);
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                const Text('Scroll direction'),
                const SizedBox(height: 8),
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(
                      value: false,
                      icon: Icon(Icons.swap_vert),
                      label: Text('Vertical'),
                    ),
                    ButtonSegment(
                      value: true,
                      icon: Icon(Icons.swap_horiz),
                      label: Text('Horizontal'),
                    ),
                  ],
                  selected: {currentHorizontal},
                  onSelectionChanged: (value) {
                    setSheet(() => currentHorizontal = value.first);
                    onHorizontal(value.first);
                  },
                ),
                if (onReader != null) ...[
                  const SizedBox(height: 8),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.chrome_reader_mode_outlined),
                    title: const Text('Reader view'),
                    subtitle: const Text(
                      'Only the text, reflowed, at a size you choose',
                    ),
                    onTap: () {
                      Navigator.pop(sheet);
                      onReader();
                    },
                  ),
                ],
                const SizedBox(height: 8),
                Text(
                  'These only change how pages are shown. The file is not '
                  'changed.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// What can be done with chosen pages. Each one saves a new PDF.
enum PdfPageAction {
  extract('Extract', Icons.file_copy_outlined),
  rotate('Rotate', Icons.rotate_right),
  delete('Delete', Icons.delete_outline);

  const PdfPageAction(this.label, this.icon);
  final String label;
  final IconData icon;
}

/// Makes a new PDF from [pages] (first is 1) and returns what to tell the
/// person, such as the name it was saved under, and the new file if one was.
typedef PdfPageEditor = Future<(String, Uri?)> Function(
  PdfPageAction action,
  List<int> pages,
);

/// A grid of page thumbnails. Tapping one calls [onPage] with its number
/// (first page is 1) and closes the sheet. When [onEdit] is given, Select lets
/// the person choose pages to extract, rotate or delete into a new file.
Future<void> showPdfPagesGrid(
  BuildContext context, {
  required PdfDocument document,
  required int current,
  required ValueChanged<int> onPage,
  PdfPageEditor? onEdit,
}) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final navigator = Navigator.maybeOf(context);
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheet) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.8,
      minChildSize: 0.4,
      maxChildSize: 0.95,
      builder: (context, scroll) => _PagesSheet(
        scroll: scroll,
        document: document,
        current: current,
        onPage: onPage,
        onEdit: onEdit,
        messenger: messenger,
        navigator: navigator,
      ),
    ),
  );
}

/// The sheet's own state, so a drag of the sheet never loses the selection.
class _PagesSheet extends StatefulWidget {
  const _PagesSheet({
    required this.scroll,
    required this.document,
    required this.current,
    required this.onPage,
    required this.onEdit,
    required this.messenger,
    required this.navigator,
  });

  final ScrollController scroll;
  final PdfDocument document;
  final int current;
  final ValueChanged<int> onPage;
  final PdfPageEditor? onEdit;
  final ScaffoldMessengerState? messenger;
  final NavigatorState? navigator;

  @override
  State<_PagesSheet> createState() => _PagesSheetState();
}

class _PagesSheetState extends State<_PagesSheet> {
  bool _selecting = false;
  bool _busy = false;
  final _chosen = <int>{};

  int get _total => widget.document.pages.length;

  Future<void> _run(PdfPageAction action) async {
    setState(() => _busy = true);
    String message;
    Uri? saved;
    try {
      (message, saved) = await widget.onEdit!(action, _chosen.toList()..sort());
    } on Object {
      message = 'PORTA could not make the new PDF.';
    }
    if (mounted) Navigator.pop(context);
    sayOpenable(widget.messenger, widget.navigator, message, saved);
  }

  void _tap(int number) {
    if (_selecting) {
      setState(() {
        if (!_chosen.remove(number)) _chosen.add(number);
      });
    } else {
      Navigator.pop(context);
      widget.onPage(number);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final total = _total;
    return LayoutBuilder(
      builder: (context, sheet) => Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 12, 8),
            // The button drops below the title when large text leaves no room.
            child: SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    _selecting
                        ? '${_chosen.length} selected'
                        : 'Pages ($total)',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  if (widget.onEdit != null && total > 0)
                    TextButton(
                      onPressed: _busy
                          ? null
                          : () => setState(() {
                              _selecting = !_selecting;
                              _chosen.clear();
                            }),
                      child: Text(_selecting ? 'Cancel' : 'Select'),
                    ),
                ],
              ),
            ),
          ),
          Expanded(
            child: GridView.builder(
              controller: widget.scroll,
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 130,
                mainAxisSpacing: 12,
                crossAxisSpacing: 12,
                childAspectRatio: 0.62,
              ),
              itemCount: total,
              itemBuilder: (context, index) {
                final number = index + 1;
                final picked = _chosen.contains(number);
                final marked = _selecting ? picked : number == widget.current;
                return Semantics(
                  button: true,
                  selected: marked,
                  label: 'Page $number',
                  child: InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: _busy ? null : () => _tap(number),
                    child: Column(
                      children: [
                        Expanded(
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              DecoratedBox(
                                decoration: BoxDecoration(
                                  border: Border.all(
                                    color: marked
                                        ? colors.primary
                                        : colors.outlineVariant,
                                    width: marked ? 3 : 1,
                                  ),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(4),
                                  child: PdfPageView(
                                    document: widget.document,
                                    pageNumber: number,
                                    maximumDpi: 72,
                                    decoration: const BoxDecoration(
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                              ),
                              if (_selecting)
                                Positioned(
                                  top: 4,
                                  right: 4,
                                  child: Icon(
                                    picked
                                        ? Icons.check_circle
                                        : Icons.radio_button_unchecked,
                                    color: colors.primary,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '$number',
                          style: Theme.of(context).textTheme.labelMedium
                              ?.copyWith(
                                fontWeight: marked
                                    ? FontWeight.bold
                                    : FontWeight.normal,
                              ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          // With large text the actions scroll, and leave the pages half.
          if (_selecting)
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: sheet.maxHeight / 2),
              child: SingleChildScrollView(
                child: SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Wrap(
                          alignment: WrapAlignment.spaceEvenly,
                          spacing: 8,
                          runSpacing: 4,
                          children: [
                            for (final action in PdfPageAction.values)
                              OutlinedButton.icon(
                                onPressed:
                                    _busy ||
                                        _chosen.isEmpty ||
                                        (action == PdfPageAction.delete &&
                                            _chosen.length == total)
                                    ? null
                                    : () => _run(action),
                                icon: Icon(action.icon),
                                label: Text(action.label),
                              ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          _busy ? 'Making the new PDF…' : 'Each one saves a new PDF next to this one. This PDF is not changed.',
                          style: Theme.of(context).textTheme.bodySmall,
                          textAlign: TextAlign.center,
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
}
