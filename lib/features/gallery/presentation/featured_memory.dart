import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../domain/memories.dart';
import 'gallery_cover.dart';

/// Today's memory, wide, above the pictures. Its picture changes every few
/// seconds; a tap plays it.
class FeaturedMemory extends StatefulWidget {
  const FeaturedMemory({super.key, required this.memory, required this.onTap});

  final Memory memory;
  final VoidCallback onTap;

  static const every = Duration(seconds: 5);

  @override
  State<FeaturedMemory> createState() => _FeaturedMemoryState();
}

class _FeaturedMemoryState extends State<FeaturedMemory> {
  Timer? _timer;
  int _index = 0;

  bool get _still => MediaQuery.disableAnimationsOf(context);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _timer?.cancel();
    _timer = _still ? null : Timer.periodic(FeaturedMemory.every, _next);
  }

  void _next(Timer timer) {
    // Not while another screen covers it.
    if (!TickerMode.valuesOf(context).enabled) return;
    setState(() => _index++);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final memory = widget.memory;
    final item = memory.items[_index % memory.items.length];
    final theme = Theme.of(context);
    // Lower on a short screen, so that pictures still show below it.
    final height = (MediaQuery.sizeOf(context).height * .28).clamp(
      132.0,
      240.0,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
      child: Semantics(
        container: true,
        button: true,
        label: 'Featured memory: ${memory.title}, ${memory.subtitle}',
        onTap: widget.onTap,
        excludeSemantics: true,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(20),
          child: SizedBox(
            height: height,
            width: double.infinity,
            child: Stack(
              fit: StackFit.expand,
              children: [
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 900),
                  layoutBuilder: (current, previous) => Stack(
                    fit: StackFit.expand,
                    children: [...previous, ?current],
                  ),
                  child: KeyedSubtree(
                    key: ValueKey(item.reference),
                    child: GalleryCover(item: item, large: true),
                  ),
                ),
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
                  left: 16,
                  right: 16,
                  bottom: 12,
                  child: Row(
                    spacing: 12,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              memory.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleLarge?.copyWith(
                                color: Colors.white,
                              ),
                            ),
                            Text(
                              memory.subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: Colors.white,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const Icon(
                        Icons.play_circle_fill,
                        color: Colors.white,
                        size: 40,
                      ),
                    ],
                  ),
                ),
                Material(
                  type: MaterialType.transparency,
                  child: InkWell(onTap: widget.onTap),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
