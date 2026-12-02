import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;

/// Data for a Flutter-only preview. The parsed DOM never becomes a browser page.
class StaticHtmlNode {
  const StaticHtmlNode({
    required this.tag,
    this.text = '',
    this.id,
    this.link,
    this.children = const [],
  });

  final String tag;
  final String text;
  final String? id;
  final String? link;
  final List<StaticHtmlNode> children;
}

class StaticHtml {
  const StaticHtml(this.nodes, {required this.limited});

  final List<StaticHtmlNode> nodes;
  final bool limited;
}

StaticHtml parseStaticHtml(String source) {
  final body = html.parse(source).body;
  final projector = _StaticProjector();
  final nodes = [
    for (final node in body?.nodes ?? const <dom.Node>[])
      ?projector.project(node, 0),
  ];
  return StaticHtml(nodes, limited: projector.limited);
}

class _StaticProjector {
  static const _blocked = {
    'script',
    'style',
    'template',
    'noscript',
    'link',
    'meta',
    'base',
    'iframe',
    'frame',
    'frameset',
    'object',
    'embed',
    'applet',
    'img',
    'picture',
    'audio',
    'video',
    'track',
    'source',
    'canvas',
    'form',
    'input',
    'textarea',
    'select',
    'option',
    'button',
    'svg',
    'math',
  };
  static const _supported = {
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
    'br',
    'hr',
    'ol',
    'ul',
    'li',
    'table',
    'thead',
    'tbody',
    'tfoot',
    'tr',
    'th',
    'td',
    'caption',
    'b',
    'strong',
    'i',
    'em',
    'u',
    's',
    'code',
    'a',
  };

  int _remaining = 5000;
  bool limited = false;

  StaticHtmlNode? project(dom.Node node, int depth) {
    if (_remaining <= 0 || depth > 40) {
      limited = true;
      return null;
    }
    _remaining--;
    if (node is dom.Text) return StaticHtmlNode(tag: '', text: node.data);
    if (node is! dom.Element ||
        node.namespaceUri != 'http://www.w3.org/1999/xhtml' ||
        _blocked.contains(node.localName)) {
      return null;
    }
    final tag = node.localName ?? '';
    // No attributes survive except section IDs and inert anchor destinations.
    final id = node.id;
    return StaticHtmlNode(
      tag: _supported.contains(tag) ? tag : 'span',
      id: id.isNotEmpty && id.length <= 128 ? id : null,
      link: tag == 'a' ? _link(node.attributes['href']) : null,
      children: [for (final child in node.nodes) ?project(child, depth + 1)],
    );
  }

  String? _link(String? value) {
    final target = value?.trim();
    if (target == null || target.isEmpty || target.length > 2048) return null;
    if (target.codeUnits.any((unit) => unit < 32 || unit == 127)) return null;
    final uri = Uri.tryParse(target);
    if (uri == null) return null;
    if (target.startsWith('#') && uri.fragment.isNotEmpty) return target;
    if ((uri.scheme == 'https' || uri.scheme == 'http') &&
        uri.host.isNotEmpty &&
        uri.userInfo.isEmpty) {
      return uri.toString();
    }
    return null;
  }
}
