import 'package:flutter/widgets.dart';
import 'package:pdfrx/pdfrx.dart';

/// Pages one under another, with room above the first for a bar that lies
/// over the view, so a document does not open with its first lines covered.
class LeadPagesLayout extends PdfPageLayoutStrategy {
  const LeadPagesLayout(this.lead);

  /// The bar's height on screen.
  final double lead;

  @override
  PdfPageLayout resolve(PdfPageLayoutContext context) {
    final pages = const SequentialPagesLayout().resolve(context);
    final size = pages.documentSize;
    if (context.viewport.width <= 0) return pages;
    // The view opens fitted to the width: the bar in document units.
    final room = lead * size.width / context.viewport.width;
    return PdfPageLayout(
      pageLayouts: [
        for (final page in pages.pageLayouts) page.shift(Offset(0, room)),
      ],
      documentSize: Size(size.width, size.height + room),
      margin: pages.margin,
      fitMode: pages.fitMode,
      primaryAxis: pages.primaryAxis,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is LeadPagesLayout && other.lead == lead;

  @override
  int get hashCode => lead.hashCode;
}
