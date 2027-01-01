import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';

import '../files/saved_message.dart';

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
    final pages = LayoutBuilder(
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
    // Back ends choosing pages before it closes the sheet.
    return PopScope(
      canPop: !_selecting,
      onPopInvokedWithResult: (popped, _) {
        if (popped) return;
        setState(() {
          _selecting = false;
          _chosen.clear();
        });
      },
      child: pages,
    );
  }
}
