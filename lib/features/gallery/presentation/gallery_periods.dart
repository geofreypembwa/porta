import 'package:material_ui/material_ui.dart';

import '../../../shared/list_notice.dart';
import '../../../shared/dock_insets.dart';
import '../../../shared/file_labels.dart';
import '../domain/gallery_item.dart';
import 'gallery_cover.dart';

/// Large cards, one for each month or year, newest first.
class GalleryPeriodList extends StatefulWidget {
  const GalleryPeriodList({
    super.key,
    required this.periods,
    required this.byYear,
    required this.onOpen,
    required this.onRefresh,
    this.startAt,
  });

  final List<GalleryPeriod> periods;
  final bool byYear;
  final ValueChanged<GalleryPeriod> onOpen;
  final Future<void> Function() onRefresh;

  /// The year whose newest card is shown first.
  final int? startAt;

  @override
  State<GalleryPeriodList> createState() => _GalleryPeriodListState();
}

class _GalleryPeriodListState extends State<GalleryPeriodList> {
  static const _gap = 16.0;

  double get _height => widget.byYear ? 220 : 270;

  late final ScrollController _scroll = () {
    final year = widget.startAt;
    final index = year == null
        ? 0
        : widget.periods.indexWhere((period) => period.date.year == year);
    return ScrollController(
      initialScrollOffset: index > 0 ? index * (_height + _gap) : 0,
      keepScrollOffset: false,
    );
  }();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.periods.isEmpty) {
      return const ListNotice('No pictures with a date yet.');
    }
    return RefreshIndicator(
      onRefresh: widget.onRefresh,
      child: ListView.builder(
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(
          12,
          12,
          12,
          bottomOverlayClearance(context),
        ),
        itemExtent: _height + _gap,
        itemCount: widget.periods.length,
        itemBuilder: (context, index) {
          final period = widget.periods[index];
          return Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: SizedBox(
                height: _height,
                width: double.infinity,
                child: _PeriodCard(
                  period: period,
                  byYear: widget.byYear,
                  onTap: () => widget.onOpen(period),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _PeriodCard extends StatelessWidget {
  const _PeriodCard({
    required this.period,
    required this.byYear,
    required this.onTap,
  });

  final GalleryPeriod period;
  final bool byYear;
  final VoidCallback onTap;

  static Widget _cover(GalleryItem item) =>
      GalleryCover(key: ValueKey(item.reference), item: item, large: true);

  /// One large picture and two small ones for a month that has them; a year
  /// is one picture.
  Widget _mosaic() {
    final items = period.items;
    if (byYear || items.length == 1) return _cover(items.first);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 2,
      children: [
        Expanded(flex: 2, child: _cover(items.first)),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 2,
            children: [
              for (final item in items.skip(1).take(2))
                Expanded(child: _cover(item)),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final date = period.date;
    final title = byYear
        ? '${date.year}'
        : '${monthNames[date.month - 1]} ${date.year}';
    final count = period.items.length;
    final detail = '$count ${count == 1 ? 'item' : 'items'}';
    return Semantics(
      container: true,
      button: true,
      label: '$title, $detail',
      onTap: onTap,
      excludeSemantics: true,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: Stack(
          fit: StackFit.expand,
          children: [
            _mosaic(),
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.center,
                  end: Alignment.bottomCenter,
                  colors: [Color(0x00000000), Color(0xCC000000)],
                ),
              ),
            ),
            Positioned(
              left: 14,
              right: 14,
              bottom: 12,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: theme.textTheme.titleLarge?.copyWith(
                      color: Colors.white,
                    ),
                  ),
                  Text(detail, style: const TextStyle(color: Colors.white)),
                ],
              ),
            ),
            Material(
              type: MaterialType.transparency,
              child: InkWell(onTap: onTap),
            ),
          ],
        ),
      ),
    );
  }
}
