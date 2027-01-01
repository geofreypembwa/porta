import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../shared/keep_awake.dart';
import '../../../shared/porta_motion.dart';
import '../../files/file_router.dart';
import '../../files/file_access.dart';
import '../../files/system_file_picker.dart' show reopenFile;
import '../../images/image_thumbnail.dart';
import '../../images/viewer_image.dart';
import '../../video/playback/video_playback.dart';
import '../../video/video_services.dart';
import '../domain/gallery_item.dart';
import '../domain/memories.dart';
import 'clip_page.dart';

/// Plays a memory: one picture after another, clips in place. A tap goes on,
/// one near the left edge goes back, and holding stops the time.
class MemoryScreen extends StatefulWidget {
  const MemoryScreen({
    super.key,
    required this.memory,
    required this.onHide,
    this.isFavorite,
    this.onFavorite,
    this.onKeep,
    this.next,
    this.onNext,
  });

  final Memory memory;
  final VoidCallback onHide;
  final bool Function(GalleryItem item)? isFavorite;

  /// Adds to Favorites, or takes out.
  final Future<void> Function(GalleryItem item)? onFavorite;

  /// Makes an album of the memory. False when it could not.
  final Future<bool> Function()? onKeep;

  /// Offered when this one is over; without it the story closes.
  final Memory? next;
  final VoidCallback? onNext;

  static const photoTime = Duration(seconds: 5);
  static const longestClip = Duration(seconds: 15);

  @override
  State<MemoryScreen> createState() => _MemoryScreenState();
}

class _MemoryScreenState extends State<MemoryScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  // Preserve: this is a clock, not an effect to shorten for reduced motion.
  late final _time = AnimationController(
    vsync: this,
    animationBehavior: AnimationBehavior.preserve,
  )..addStatusListener(_timeChanged);
  int _index = 0;
  bool _paused = false;
  bool _over = false;
  bool _kept = false;
  bool _keeping = false;
  VideoPlayback? _playback;

  List<GalleryItem> get _items => widget.memory.items;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _show(0);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final playback = VideoScope.of(context).playback;
    if (playback == _playback) return;
    _playback?.removeListener(_holdClip);
    _playback = playback..addListener(_holdClip);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _pause(true);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _playback?.removeListener(_holdClip);
    _time.dispose();
    super.dispose();
  }

  void _show(int index) {
    final clip = _items[index].clip;
    final length = clip?.duration;
    _time.duration = clip == null
        ? MemoryScreen.photoTime
        : length == null || length > MemoryScreen.longestClip
        ? MemoryScreen.longestClip
        : length;
    _index = index;
    _paused = false;
    _over = false;
    _time.forward(from: 0);
  }

  void _timeChanged(AnimationStatus status) {
    if (status == AnimationStatus.completed) _step(1);
  }

  /// Past the last picture the memory is over.
  void _step(int direction) {
    final next = _index + direction;
    if (next >= _items.length) {
      if (widget.next == null) {
        unawaited(Navigator.of(context).maybePop());
      } else {
        _time.stop();
        setState(() => _over = true);
        _holdClip();
      }
    } else {
      setState(() => _show(next < 0 ? 0 : next));
    }
  }

  void _pause(bool paused) {
    if (paused == _paused || _over || !mounted) return;
    setState(() => _paused = paused);
    paused ? _time.stop() : _time.forward();
    if (paused) {
      _holdClip();
    } else if (_playsClip && !_playback!.playing) {
      unawaited(_playback!.togglePlay());
    }
  }

  bool get _playsClip {
    final clip = _items[_index].clip;
    return clip != null && _playback?.item?.reference == clip.reference;
  }

  /// A clip goes no further while the memory stands still, even one that has
  /// only now loaded.
  void _holdClip() {
    if ((_paused || _over) && _playsClip && _playback!.playing) {
      unawaited(_playback!.pause());
    }
  }

  /// From the start, which for a memory of one clip is the clip still there.
  void _again() {
    setState(() => _show(0));
    if (_playsClip) {
      unawaited(_playback!.seek(Duration.zero).then((_) => _playback!.play()));
    }
  }

  Future<void> _favorite() async {
    await widget.onFavorite?.call(_items[_index]);
    if (mounted) setState(() {});
  }

  Future<void> _keep() async {
    if (_keeping || _kept) return;
    _keeping = true;
    final kept = await widget.onKeep?.call() ?? false;
    _keeping = false;
    if (mounted) setState(() => _kept = kept);
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowRight:
        _step(1);
      case LogicalKeyboardKey.arrowLeft:
        _step(-1);
      case LogicalKeyboardKey.space:
        _pause(!_paused);
      case LogicalKeyboardKey.escape:
        unawaited(Navigator.of(context).maybePop());
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  Widget _button(String label, IconData icon, VoidCallback onPressed) =>
      IconButton(
        tooltip: label,
        icon: Icon(icon),
        color: Colors.white,
        style: IconButton.styleFrom(backgroundColor: const Color(0x99000000)),
        onPressed: onPressed,
      );

  @override
  Widget build(BuildContext context) {
    final item = _items[_index];
    const white = TextStyle(color: Colors.white);
    return Scaffold(
      backgroundColor: Colors.black,
      body: Focus(
        autofocus: true,
        onKeyEvent: _key,
        child: KeepAwake(
          enabled: !_paused && !_over,
          child: Stack(
            fit: StackFit.expand,
            children: [
              // One photo crosses into the next; a clip comes at once, so
              // that only one is ever playing.
              AnimatedSwitcher(
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 600),
                layoutBuilder: (current, previous) => Stack(
                  fit: StackFit.expand,
                  children: [...previous, ?current],
                ),
                child: item.clip == null
                    ? KeyedSubtree(
                        key: ValueKey(item.reference),
                        child: _drifting(_index, item),
                      )
                    : const SizedBox.shrink(),
              ),
              if (item.clip case final clip?)
                ClipPage(
                  key: ValueKey(item.reference),
                  clip: clip,
                  current: true,
                  controls: false,
                  onTap: () {},
                  autoplay: true,
                ),
              LayoutBuilder(
                builder: (context, bounds) => Semantics(
                  container: true,
                  label:
                      '${widget.memory.title}, ${_index + 1} of '
                      '${_items.length}',
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapUp: (tap) => _step(
                      tap.localPosition.dx < bounds.maxWidth / 3 ? -1 : 1,
                    ),
                    onLongPressStart: (_) => _pause(true),
                    onLongPressEnd: (_) => _pause(false),
                  ),
                ),
              ),
              SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    children: [
                      AnimatedBuilder(
                        animation: _time,
                        builder: (context, _) => Row(
                          spacing: 3,
                          children: [
                            for (var i = 0; i < _items.length; i++)
                              Expanded(
                                child: LinearProgressIndicator(
                                  value: i < _index
                                      ? 1
                                      : i > _index
                                      ? 0
                                      : _time.value,
                                  color: Colors.white,
                                  backgroundColor: const Color(0x55FFFFFF),
                                  minHeight: 3,
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        spacing: 8,
                        children: [
                          _button(
                            'Close',
                            Icons.close,
                            () => unawaited(Navigator.of(context).maybePop()),
                          ),
                          const Spacer(),
                          if (widget.onFavorite != null) _heart(item),
                          if (widget.onKeep != null)
                            _button(
                              _kept ? 'Kept as an album' : 'Keep as album',
                              _kept
                                  ? Icons.library_add_check
                                  : Icons.library_add_outlined,
                              () => unawaited(_keep()),
                            ),
                          _button(
                            _paused ? 'Play' : 'Pause',
                            _paused ? Icons.play_arrow : Icons.pause,
                            () => _pause(!_paused),
                          ),
                          _button(
                            'Hide this memory',
                            Icons.visibility_off_outlined,
                            () {
                              widget.onHide();
                              unawaited(Navigator.of(context).maybePop());
                            },
                          ),
                        ],
                      ),
                      const Spacer(),
                      IgnorePointer(
                        child: Align(
                          alignment: Alignment.bottomLeft,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                widget.memory.title,
                                style: Theme.of(context).textTheme.headlineSmall
                                    ?.copyWith(color: Colors.white),
                              ),
                              Text(widget.memory.subtitle, style: white),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (_over) _end(context),
            ],
          ),
        ),
      ),
    );
  }

  /// A photo that moves slowly closer while it is shown, one towards one side
  /// and the next towards the other.
  Widget _drifting(int index, GalleryItem item) {
    final picture = _StoryPicture(item: item);
    if (MediaQuery.disableAnimationsOf(context)) return picture;
    final towards = [
      Alignment.topLeft,
      Alignment.bottomRight,
      Alignment.topRight,
      Alignment.bottomLeft,
    ][index % 4];
    return ClipRect(
      child: AnimatedBuilder(
        animation: _time,
        child: picture,
        builder: (_, child) => Transform.scale(
          // The one crossing out stays where it ended.
          scale: 1 + .12 * (index == _index ? _time.value : 1),
          alignment: towards,
          child: child,
        ),
      ),
    );
  }

  Widget _heart(GalleryItem item) {
    final on = widget.isFavorite?.call(item) ?? false;
    return IconButton(
      tooltip: on ? 'Remove from Favorites' : 'Add to Favorites',
      color: Colors.white,
      style: IconButton.styleFrom(backgroundColor: const Color(0x99000000)),
      onPressed: () => unawaited(_favorite()),
      icon: AnimatedSwitcher(
        duration: PortaMotion.of(context),
        transitionBuilder: (child, animation) => ScaleTransition(
          scale: CurvedAnimation(parent: animation, curve: Curves.easeOutBack),
          child: child,
        ),
        child: Icon(on ? Icons.star : Icons.star_outline, key: ValueKey(on)),
      ),
    );
  }

  Widget _end(BuildContext context) {
    final next = widget.next!;
    return ColoredBox(
      color: const Color(0xD9000000),
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              spacing: 12,
              children: [
                const Text('Next', style: TextStyle(color: Colors.white70)),
                Text(
                  '${next.title}\n${next.subtitle}',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.titleLarge
                      ?.copyWith(color: Colors.white),
                ),
                FilledButton.icon(
                  onPressed: widget.onNext,
                  icon: const Icon(Icons.play_arrow),
                  label: const Text('Play next'),
                ),
                TextButton(onPressed: _again, child: const Text('Watch again')),
                TextButton(
                  onPressed: () => unawaited(Navigator.of(context).maybePop()),
                  child: const Text('Close'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A photo filling the screen: its thumbnail first, then a sharper one.
class _StoryPicture extends StatefulWidget {
  const _StoryPicture({required this.item});

  final GalleryItem item;

  @override
  State<_StoryPicture> createState() => _StoryPictureState();
}

class _StoryPictureState extends State<_StoryPicture> {
  SelectedFile? _opened;
  ViewerImage? _image;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final file = widget.item.file;
    try {
      final opened = await reopenFile(file.reference, file.details);
      if (opened == null) return;
      if (!mounted) return await _release(opened);
      _opened = opened;
      final route = await routeFile(opened);
      if (route is! ImageRoute) return;
      final image = await loadViewerImage(opened, route.format);
      if (mounted) setState(() => _image = image);
    } on ImageOpenProblem {
      // The thumbnail stays.
    } on Exception {
      // The thumbnail stays.
    }
  }

  static Future<void> _release(SelectedFile? file) async {
    try {
      await file?.releaseSelection?.call();
    } on Exception {
      // The file may already be gone; nothing else holds it.
    }
  }

  @override
  void dispose() {
    unawaited(_image?.preview.evict());
    unawaited(_release(_opened));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final thumbnail = ImageThumbnail(
      file: widget.item.file,
      version: widget.item.photo?.signature,
      fit: BoxFit.contain,
      plain: true,
      size: 640,
    );
    final image = _image;
    if (image == null) return thumbnail;
    return Image(
      image: image.preview,
      fit: BoxFit.contain,
      gaplessPlayback: true,
      semanticLabel: widget.item.file.details.name,
      frameBuilder: (_, child, frame, _) => frame == null ? thumbnail : child,
      errorBuilder: (_, _, _) => thumbnail,
    );
  }
}
