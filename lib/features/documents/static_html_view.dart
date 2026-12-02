import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'static_html.dart';

class StaticHtmlView extends StatefulWidget {
  const StaticHtmlView({
    super.key,
    required this.document,
    required this.textSize,
  });

  final StaticHtml document;
  final double textSize;

  @override
  State<StaticHtmlView> createState() => _StaticHtmlViewState();
}

class _StaticHtmlViewState extends State<StaticHtmlView> {
  static const _blockTags = {
    'div',
    'section',
    'article',
    'main',
    'header',
    'footer',
    'aside',
    'nav',
    'figure',
    'figcaption',
    'p',
    'h1',
    'h2',
    'h3',
    'h4',
    'h5',
    'h6',
    'blockquote',
    'pre',
    'hr',
    'ol',
    'ul',
    'li',
    'table',
    'caption',
  };
  static final _space = RegExp(r'[ \t\n\r\f]+');
  final _anchors = <String, GlobalKey>{};
  final _usedAnchors = <String>{};

  @override
  Widget build(BuildContext context) {
    _usedAnchors.clear();
    final blocks = _blocks(widget.document.nodes);
    return SelectionArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 860),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  widget.document.limited
                      ? 'Simplified preview. Some content exceeds the preview limit. Use View source for the original HTML.'
                      : 'Static preview. Styles, media, and interactive content are omitted.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 14),
                if (blocks.isEmpty)
                  const Text('This page has no content that can be previewed.')
                else
                  ...blocks,
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _blocks(List<StaticHtmlNode> nodes) {
    final result = <Widget>[];
    final pending = <StaticHtmlNode>[];
    void flush() {
      if (pending.any(
        (node) => node.tag.isNotEmpty || node.text.trim().isNotEmpty,
      )) {
        result.add(_paragraph(pending));
      }
      pending.clear();
    }

    for (final node in nodes) {
      if (_blockTags.contains(node.tag)) {
        flush();
        result.add(_block(node));
      } else {
        pending.add(node);
      }
    }
    flush();
    return result;
  }

  Widget _block(StaticHtmlNode node) {
    final heading = node.tag.length == 2 && node.tag.startsWith('h')
        ? int.tryParse(node.tag[1])
        : null;
    final colors = Theme.of(context).colorScheme;
    final child = switch (node.tag) {
      'p' || 'caption' => _paragraph(node.children),
      'h1' || 'h2' || 'h3' || 'h4' || 'h5' || 'h6' => Semantics(
        header: true,
        child: _paragraph(
          node.children,
          style: TextStyle(
            fontSize: widget.textSize + math.max(2, 18 - (heading ?? 1) * 3),
            fontWeight: FontWeight.w700,
            height: 1.22,
          ),
        ),
      ),
      'pre' => _panel(
        colors.surfaceContainerHighest,
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: _paragraph(
            node.children,
            preformatted: true,
            style: TextStyle(
              fontSize: widget.textSize,
              fontFamily: 'monospace',
            ),
          ),
        ),
      ),
      'blockquote' => _panel(
        colors.secondaryContainer,
        _column(_blocks(node.children)),
      ),
      'ul' || 'ol' => _list(node),
      'table' => _table(node),
      'hr' => const Divider(),
      _ => _column(_blocks(node.children)),
    };
    final id = node.id;
    return id != null && _usedAnchors.add(id)
        ? KeyedSubtree(
            key: _anchors.putIfAbsent(id, GlobalKey.new),
            child: child,
          )
        : child;
  }

  Widget _column(List<Widget> children) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: children,
  );

  Widget _panel(Color color, Widget child) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Padding(padding: const EdgeInsets.all(12), child: child),
    ),
  );

  Widget _list(StaticHtmlNode node) {
    final items = node.children.where((child) => child.tag == 'li').toList();
    return _column([
      for (var index = 0; index < items.length; index++)
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: widget.textSize * 2.2,
              child: Text(
                node.tag == 'ol' ? '${index + 1}.' : '•',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: widget.textSize),
              ),
            ),
            Expanded(child: _column(_blocks(items[index].children))),
          ],
        ),
    ]);
  }

  Widget _table(StaticHtmlNode node) {
    final rows = [
      for (final child in node.children)
        if (child.tag == 'tr')
          child
        else if (const {'thead', 'tbody', 'tfoot'}.contains(child.tag))
          ...child.children.where((row) => row.tag == 'tr'),
    ];
    final cells = [
      for (final row in rows.take(100))
        row.children
            .where((cell) => cell.tag == 'th' || cell.tag == 'td')
            .take(16)
            .toList(),
    ];
    final columns = cells.fold(0, (count, row) => math.max(count, row.length));
    if (columns == 0) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            width: math.max(
              constraints.maxWidth,
              columns * widget.textSize * 5,
            ),
            child: Table(
              border: TableBorder.all(
                color: Theme.of(context).colorScheme.outlineVariant,
              ),
              children: [
                for (final row in cells)
                  TableRow(
                    children: [
                      for (var column = 0; column < columns; column++)
                        Padding(
                          padding: const EdgeInsets.all(8),
                          child: column < row.length
                              ? _paragraph(
                                  row[column].children,
                                  style: row[column].tag == 'th'
                                      ? const TextStyle(
                                          fontWeight: FontWeight.bold,
                                        )
                                      : null,
                                )
                              : const SizedBox.shrink(),
                        ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _paragraph(
    List<StaticHtmlNode> nodes, {
    TextStyle? style,
    bool preformatted = false,
  }) {
    final base = TextStyle(
      fontSize: widget.textSize,
      height: 1.45,
    ).merge(style);
    var leading = true;
    var afterSpace = false;
    final parts = <InlineSpan>[];

    void addText(String raw, TextStyle format) {
      var text = preformatted ? raw : raw.replaceAll(_space, ' ');
      if (!preformatted && (leading || afterSpace) && text.startsWith(' ')) {
        text = text.substring(1);
      }
      if (text.isEmpty) return;
      leading = false;
      afterSpace = text.endsWith(' ');
      parts.add(TextSpan(text: text, style: format));
    }

    void add(StaticHtmlNode node, TextStyle format) {
      if (node.tag.isEmpty) {
        addText(node.text, format);
        return;
      }
      if (node.tag == 'br') {
        parts.add(const TextSpan(text: '\n'));
        leading = true;
        return;
      }
      if (node.link case final target?) {
        final title = _flatten(node).replaceAll(_space, ' ').trim();
        if (title.isEmpty) return;
        leading = false;
        afterSpace = false;
        parts.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: Semantics(
              link: true,
              child: InkWell(
                onTap: () => _follow(target),
                child: Text(
                  title,
                  style: format.copyWith(
                    color: Theme.of(context).colorScheme.primary,
                    decoration: TextDecoration.underline,
                  ),
                ),
              ),
            ),
          ),
        );
        return;
      }
      final childStyle = switch (node.tag) {
        'b' || 'strong' => format.copyWith(fontWeight: FontWeight.bold),
        'i' || 'em' => format.copyWith(fontStyle: FontStyle.italic),
        'u' => format.copyWith(decoration: TextDecoration.underline),
        's' => format.copyWith(decoration: TextDecoration.lineThrough),
        'code' => format.copyWith(fontFamily: 'monospace'),
        _ => format,
      };
      for (final child in node.children) {
        add(child, childStyle);
      }
    }

    for (final node in nodes) {
      add(node, base);
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Text.rich(
        TextSpan(children: parts),
        style: base,
        softWrap: !preformatted,
      ),
    );
  }

  String _flatten(StaticHtmlNode node) =>
      node.text + node.children.map(_flatten).join();

  Future<void> _follow(String target) async {
    if (target.startsWith('#')) {
      final section = _anchors[Uri.parse(target).fragment]?.currentContext;
      if (section != null) {
        await Scrollable.ensureVisible(
          section,
          duration: const Duration(milliseconds: 180),
        );
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('This section is unavailable in the preview.'),
          ),
        );
      }
      return;
    }
    // A document URL is displayed as text. It never reaches a URL launcher.
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Link address'),
        content: SelectableText(target),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Done'),
          ),
        ],
      ),
    );
  }
}
