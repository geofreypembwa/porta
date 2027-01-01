import 'package:material_ui/material_ui.dart';

import 'markdown.dart';

/// Markdown drawn from its blocks. Nothing in it is fetched or followed.
class MarkdownView extends StatelessWidget {
  const MarkdownView({
    super.key,
    required this.blocks,
    required this.textSize,
    this.topInset = 0,
    this.controller,
    this.end,
  });

  final ScrollController? controller;

  final List<Block> blocks;
  final double textSize;

  /// Room at the top that a bar lies over.
  final double topInset;

  /// Shown after the last block.
  final Widget? end;

  TextSpan _spans(BuildContext context, List<Run> runs) {
    final colors = Theme.of(context).colorScheme;
    return TextSpan(
      children: [
        for (final run in runs)
          TextSpan(
            text: run.text,
            style: TextStyle(
              fontWeight: run.bold ? FontWeight.w700 : null,
              fontStyle: run.italic ? FontStyle.italic : null,
              fontFamily: run.code ? 'monospace' : null,
              backgroundColor: run.code ? colors.surfaceContainerHighest : null,
              color: run.link ? colors.primary : null,
              decoration: run.strike
                  ? TextDecoration.lineThrough
                  : run.link
                  ? TextDecoration.underline
                  : null,
            ),
          ),
      ],
    );
  }

  Widget _block(BuildContext context, Block block) {
    final colors = Theme.of(context).colorScheme;
    final base = TextStyle(fontSize: textSize, height: 1.45);
    Widget words(List<Run> runs, [TextStyle? style]) =>
        Text.rich(_spans(context, runs), style: style ?? base);

    final Widget child;
    switch (block.kind) {
      case BlockKind.paragraph:
        child = words(block.runs);
      case BlockKind.heading:
        const scale = [1.75, 1.5, 1.3, 1.15, 1.05, 1.0];
        child = Semantics(
          header: true,
          child: Padding(
            padding: const EdgeInsets.only(top: 8),
            child: words(
              block.runs,
              base.copyWith(
                fontSize: textSize * scale[block.level - 1],
                fontWeight: FontWeight.w700,
                height: 1.25,
              ),
            ),
          ),
        );
      case BlockKind.item:
        child = Padding(
          padding: EdgeInsets.only(left: 16.0 * block.level),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ConstrainedBox(
                constraints: BoxConstraints(minWidth: textSize * 1.6),
                child: Text('${block.marker} ', style: base),
              ),
              Expanded(child: words(block.runs)),
            ],
          ),
        );
      case BlockKind.code:
        child = Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: colors.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(8),
          ),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Text(
              block.text,
              style: base.copyWith(
                fontFamily: 'monospace',
                fontSize: textSize * 0.9,
              ),
            ),
          ),
        );
      case BlockKind.table:
        final columns = block.rows.fold(
          1,
          (most, row) => row.length > most ? row.length : most,
        );
        child = SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Table(
            defaultColumnWidth: const IntrinsicColumnWidth(),
            border: TableBorder.all(color: colors.outlineVariant),
            children: [
              for (final (index, row) in block.rows.indexed)
                TableRow(
                  children: [
                    for (var i = 0; i < columns; i++)
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 320),
                          child: words(
                            i < row.length ? row[i] : const [],
                            index == 0
                                ? base.copyWith(fontWeight: FontWeight.w700)
                                : base,
                          ),
                        ),
                      ),
                  ],
                ),
            ],
          ),
        );
      case BlockKind.rule:
        child = const Divider();
    }
    if (block.quote == 0) return child;
    return Container(
      margin: EdgeInsets.only(left: 12.0 * (block.quote - 1)),
      padding: const EdgeInsets.only(left: 12),
      decoration: BoxDecoration(
        border: Border(left: BorderSide(color: colors.primary, width: 3)),
      ),
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) => SelectionArea(
    child: ListView.builder(
      controller: controller,
      padding: EdgeInsets.fromLTRB(16, topInset + 12, 16, 24),
      itemCount: blocks.length + (end == null ? 0 : 1),
      itemBuilder: (context, index) => index == blocks.length
          ? end!
          : Padding(
              // The items of one list stand close together.
              padding: EdgeInsets.only(
                bottom: blocks[index].kind == BlockKind.item ? 4 : 12,
              ),
              child: _block(context, blocks[index]),
            ),
    ),
  );
}
