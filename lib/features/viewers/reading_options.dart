import 'package:material_ui/material_ui.dart';

import '../documents/data/document_store.dart';

/// How a [PageTone] looks on screen. The tint is a colour filter over the
/// drawn pages, so the file, its text and search are exactly as before.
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

/// One choice in a segmented group of the reading options sheet.
class ReaderOption<T> {
  const ReaderOption(this.value, this.label, this.icon);

  final T value;
  final String label;
  final IconData icon;
}

/// The paging options: one scroll of pages, or one page at a time.
class PagingChoice extends StatelessWidget {
  const PagingChoice({
    super.key,
    required this.paging,
    required this.onChanged,
  });

  final PagingMode paging;
  final ValueChanged<PagingMode> onChanged;

  @override
  Widget build(BuildContext context) {
    return SegmentedButton<PagingMode>(
      segments: const [
        ButtonSegment(
          value: PagingMode.continuous,
          icon: Icon(Icons.swap_vert),
          label: Text('Continuous'),
        ),
        ButtonSegment(
          value: PagingMode.page,
          icon: Icon(Icons.auto_stories_outlined),
          label: Text('Page by page'),
        ),
      ],
      selected: {paging},
      onSelectionChanged: (value) => onChanged(value.first),
    );
  }
}

/// The one Reading options sheet for PDF, Word and slides. A section is left
/// out when its option is null. Every choice is kept for the file type and
/// applies at once.
Future<void> showReaderOptions(
  BuildContext context, {
  required PagingMode paging,
  required ValueChanged<PagingMode> onPaging,
  List<ReaderOption<bool>>? fit,
  bool? fitValue,
  ValueChanged<bool>? onFit,
  PageTone? tone,
  ValueChanged<PageTone>? onTone,
  bool? horizontal,
  ValueChanged<bool>? onHorizontal,
  String readerLabel = 'Reader view',
  String readerSubtitle = 'Only the text, reflowed, at a size you choose',
  VoidCallback? onReader,
}) {
  assert((fit == null) == (onFit == null));
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheet) {
      var currentPaging = paging;
      var currentFit = fitValue;
      var currentTone = tone ?? PageTone.original;
      var currentHorizontal = horizontal ?? false;
      return StatefulBuilder(
        builder: (context, setSheet) => ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.85,
          ),
          child: SafeArea(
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
                  if (fit != null) ...[
                    const SizedBox(height: 16),
                    const Text('Fit'),
                    const SizedBox(height: 8),
                    SegmentedButton<bool>(
                      segments: [
                        for (final option in fit)
                          ButtonSegment(
                            value: option.value,
                            icon: Icon(option.icon),
                            label: Text(option.label),
                          ),
                      ],
                      selected: {currentFit ?? fit.first.value},
                      onSelectionChanged: (value) {
                        setSheet(() => currentFit = value.first);
                        onFit!(value.first);
                      },
                    ),
                  ],
                  if (tone != null) ...[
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
                              onTone?.call(option);
                            },
                          ),
                      ],
                    ),
                  ],
                  if (horizontal != null) ...[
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
                        onHorizontal?.call(value.first);
                      },
                    ),
                  ],
                  if (onReader != null) ...[
                    const SizedBox(height: 8),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.chrome_reader_mode_outlined),
                      title: Text(readerLabel),
                      subtitle: Text(readerSubtitle),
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
        ),
      );
    },
  );
}
