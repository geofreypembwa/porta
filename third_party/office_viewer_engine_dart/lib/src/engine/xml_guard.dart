import 'package:office_viewer/office_viewer.dart' show ResourceLimitError;
import 'package:xml/xml.dart';

import 'limits.dart';

/// Parses [text] and enforces [limits]'s XML element-count and nesting caps.
///
/// `package:xml` builds the tree eagerly, so the guard runs after parsing. It
/// bounds the downstream walk and rendering; the package reader also caps the
/// bytes of each part. A part that is still too deep for the XML parser itself
/// is rejected by the parser before this guard can run.
XmlDocument parseXmlGuarded(
  String text,
  ResourceLimits limits, {
  String? part,
}) {
  final document = XmlDocument.parse(text);
  _enforce(document, limits, part);
  return document;
}

void _enforce(XmlDocument document, ResourceLimits limits, String? part) {
  final label = part == null ? '' : ' in $part';
  var count = 0;
  final stack = <(XmlElement, int)>[];
  for (final element in document.children.whereType<XmlElement>()) {
    stack.add((element, 1));
  }
  while (stack.isNotEmpty) {
    final (element, depth) = stack.removeLast();
    count++;
    if (count > limits.maxElementCount) {
      throw ResourceLimitError(
        'XML element limit exceeded$label (${limits.maxElementCount})',
      );
    }
    if (depth > limits.maxXmlDepth) {
      throw ResourceLimitError(
        'XML nesting limit exceeded$label (${limits.maxXmlDepth})',
      );
    }
    for (final child in element.childElements) {
      stack.add((child, depth + 1));
    }
  }
}
