import 'package:material_ui/material_ui.dart';

/// The bottom bar shared by the PDF, Word and slides viewers: a thin line to
/// move through the pages, and one row of actions. The line hides when there
/// is only one page.
class ReaderBottomBar extends StatefulWidget {
  const ReaderBottomBar({
    super.key,
    required this.page,
    required this.total,
    required this.pageName,
    required this.onGoTo,
    required this.actions,
    this.onLabel,
  });

  /// The page or slide on screen, counted from 1.
  final int page;

  /// How many pages or slides there are.
  final int total;

  /// "Page" or "Slide".
  final String pageName;

  /// Called with the page or slide to show, counted from 1.
  final ValueChanged<int> onGoTo;

  /// Called when "Page X of Y" is tapped. Null disables the button.
  final VoidCallback? onLabel;

  /// The buttons after "Page X of Y", in order.
  final List<Widget> actions;

  @override
  State<ReaderBottomBar> createState() => _ReaderBottomBarState();
}

class _ReaderBottomBarState extends State<ReaderBottomBar> {
  /// The slider's value while a finger is on it; the page changes on release.
  double? _drag;

  @override
  Widget build(BuildContext context) {
    final page = widget.page;
    final total = widget.total;
    final name = widget.pageName.toLowerCase();
    Widget arrow(String tooltip, IconData icon, int? target) => IconButton(
      tooltip: tooltip,
      padding: EdgeInsets.zero,
      visualDensity: VisualDensity.compact,
      constraints: const BoxConstraints(minWidth: 40, minHeight: 32),
      onPressed: target == null ? null : () => widget.onGoTo(target),
      icon: Icon(icon, size: 22),
    );
    final slider = SizedBox(
      height: 32,
      child: Row(
        children: [
          arrow(
            'Previous $name',
            Icons.chevron_left,
            page > 1 ? page - 1 : null,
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
                      value: (_drag ?? page.toDouble()).clamp(
                        1,
                        total.toDouble(),
                      ),
                      min: 1,
                      max: total.toDouble(),
                      divisions: total - 1,
                      label: '${(_drag ?? page).round()}',
                      semanticFormatterCallback: (value) =>
                          '${widget.pageName} ${value.round()} of $total',
                      onChanged: (value) => setState(() => _drag = value),
                      onChangeEnd: (value) {
                        setState(() => _drag = null);
                        widget.onGoTo(value.round());
                      },
                    ),
                  )
                : const SizedBox.shrink(),
          ),
          arrow(
            'Next $name',
            Icons.chevron_right,
            page < total ? page + 1 : null,
          ),
        ],
      ),
    );
    final label = TextButton(
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 4),
      ),
      onPressed: total > 1 ? widget.onLabel : null,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text('${widget.pageName} $page of $total'),
      ),
    );
    final buttons = [label, ...widget.actions];
    return LayoutBuilder(
      builder: (context, constraints) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 0, 4, 2),
        child: constraints.maxWidth < 640
            ? Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  slider,
                  Row(
                    children: [
                      for (final button in buttons) Expanded(child: button),
                    ],
                  ),
                ],
              )
            : Row(
                children: [
                  Expanded(child: slider),
                  ...buttons,
                ],
              ),
      ),
    );
  }
}
