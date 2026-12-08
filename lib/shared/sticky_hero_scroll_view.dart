import 'package:material_ui/material_ui.dart';

/// A page body whose identity hero scrolls away first and only returns at the
/// very top, matching the Audio and Video workspace behavior.
///
/// [body] must contain a scrollable that uses the primary scroll controller,
/// such as `TrackListView(usePrimaryScroll: true)` or
/// `CustomScrollView(primary: true)`.
class StickyHeroScrollView extends StatelessWidget {
  const StickyHeroScrollView({
    super.key,
    required this.hero,
    required this.body,
  });

  final Widget hero;
  final Widget body;

  @override
  Widget build(BuildContext context) => NestedScrollView(
    headerSliverBuilder: (context, _) => [SliverToBoxAdapter(child: hero)],
    body: body,
  );
}
