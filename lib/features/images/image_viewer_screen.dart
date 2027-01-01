import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/porta_theme.dart';
import '../../shared/file_labels.dart';
import '../../shared/keep_awake.dart';
import '../../shared/messages.dart';
import '../files/file_access.dart';
import '../files/file_action_list.dart';
import '../files/file_actions.dart';
import '../files/file_details.dart';
import '../files/file_operations.dart';
import '../files/file_router.dart';
import '../files/system_file_picker.dart' show reopenFile;
import '../library/local_library.dart';
import '../viewers/viewer_chrome.dart';
import 'domain/image_item.dart';
import 'edit/image_editor_screen.dart';
import 'formats/convert.dart';
import 'exif_info.dart';
import 'image_services.dart';
import 'image_thumbnail.dart';
import 'tools/save_copy.dart';
import 'viewer_image.dart';
import 'zoomable_image.dart';
import '../../shared/porta_motion.dart';

/// Builds a page for a file that is not a picture, such as a clip in Gallery.
/// Returns null for pictures. [controls] is whether the viewer's bars show.
typedef ViewerPageBuilder = Widget? Function(
  LibraryFile file, {
  required bool current,
  required bool controls,
  required VoidCallback onTap,
});

/// Shows one image and, when it was opened from a list, the others of that
/// list as pages beside it. Rotation is a view setting only: the file is
/// never written to.
class ImageViewerScreen extends StatefulWidget {
  const ImageViewerScreen({
    super.key,
    required SelectedFile this.file,
    required ImageFormat this.format,
    this.gallery,
  }) : otherPage = null,
       otherCover = null,
       onDeleted = null;

  /// Opens a list of files directly. Each is opened when its page is near.
  const ImageViewerScreen.browse({
    super.key,
    required ImageGallery this.gallery,
    this.otherPage,
    this.otherCover,
    this.onDeleted,
  }) : file = null,
       format = null;

  /// The picture that was opened, unless the viewer opens its list itself.
  final SelectedFile? file;
  final ImageFormat? format;

  /// The list this image belongs to. When null the viewer asks the Images
  /// services for the list offered by the screen that opened it.
  final ImageGallery? gallery;

  /// Pages for files that are not pictures.
  final ViewerPageBuilder? otherPage;

  /// Small pictures for those files in the strip. Null for pictures.
  final Widget? Function(LibraryFile file)? otherCover;

  /// Called after a file was deleted here or moved into Haven.
  final VoidCallback? onDeleted;

  @override
  State<ImageViewerScreen> createState() => _ImageViewerScreenState();
}

/// One page: the file, and what is known once it has been opened.
class _Entry {
  _Entry(this.details, this.reference, {this.opened, this.format});

  // A renamed or moved picture stays on screen under its new name.
  FileDetails details;
  Uri? reference;

  /// The first picture arrives already open; its caller releases it.
  final SelectedFile? opened;
  ImageFormat? format;
  ViewerImage? loaded;
  final view = GlobalKey<ZoomableImageState>();

  LibraryFile? get file => switch (reference) {
    final reference? => LibraryFile(reference, details),
    null => null,
  };
}

class _ImageViewerScreenState extends State<ImageViewerScreen> {
  static final _dark = portaTheme(Brightness.dark);
  static const _shade = Color(0xCC000000);

  final _focus = FocusNode();
  final _entries = <_Entry>[];
  late final PageController _pages;

  /// Goes up when the current page's zoom, turn or picture changed.
  final _viewChanged = ValueNotifier<int>(0);
  int _index = 0;
  bool _controls = true;
  bool _zoomed = false;
  int _pointers = 0;
  double _drag = 0;
  bool _dragging = false;

  /// Running while the pictures move on by themselves.
  Timer? _show;
  static const _showEach = Duration(seconds: 4);

  _Entry get _entry => _entries[_index];
  ZoomableImageState? get _view => _entry.view.currentState;

  @override
  void initState() {
    super.initState();
    final file = widget.file;
    final gallery =
        widget.gallery ??
        ImageScope.read(context)?.takeGallery(file?.reference ?? Uri());
    final first = file == null
        ? null
        : _Entry(
            file.details,
            file.reference,
            opened: file,
            format: widget.format,
          );
    _index = gallery?.index ?? 0;
    _entries.addAll([
      if (gallery == null)
        first!
      else
        for (final (index, file) in gallery.files.indexed)
          index == gallery.index && first != null
              ? first
              : _Entry(file.details, file.reference),
    ]);
    _pages = PageController(initialPage: _index);
  }

  @override
  void dispose() {
    _show?.cancel();
    if (!_controls) _systemBars(shown: true);
    _pages.dispose();
    _focus.dispose();
    _viewChanged.dispose();
    super.dispose();
  }

  void _systemBars({required bool shown}) {
    if (!Platform.isAndroid && !Platform.isIOS) return;
    unawaited(
      SystemChrome.setEnabledSystemUIMode(
        shown ? SystemUiMode.edgeToEdge : SystemUiMode.immersiveSticky,
      ),
    );
  }

  /// A tap during a slideshow ends it.
  void _toggleControls() {
    if (_show != null) {
      _show!.cancel();
      _show = null;
    }
    setState(() => _controls = !_controls);
    _systemBars(shown: _controls);
  }

  void _startShow() {
    setState(() {
      _controls = false;
      _show = Timer.periodic(_showEach, (_) => _showNext());
    });
    _systemBars(shown: false);
  }

  void _showNext() {
    // Round again after the last.
    if (_index == _entries.length - 1) {
      _pages.jumpToPage(0);
    } else {
      _step(1);
    }
  }

  Future<void> _saveCopy(ImageServices images, _Entry entry) async {
    final loaded = entry.loaded;
    if (loaded == null) return;
    final size = loaded.width > loaded.height ? loaded.width : loaded.height;
    final shown = loaded.reduced ? 4096 / size : 1.0;
    final choice = await chooseCopy(
      context,
      width: (loaded.width * shown).round(),
      height: (loaded.height * shown).round(),
      canWriteJpeg: images.platform.android,
    );
    if (choice == null || !mounted) return;
    final Uri saved;
    try {
      final picture = await decodedPicture(loaded.provider);
      try {
        saved = await saveCopy(
          file: entry.file!,
          picture: picture,
          choice: choice,
          platform: images.platform,
        );
      } finally {
        picture.dispose();
      }
    } on CopyFailure catch (failure) {
      if (mounted) _say(failure.message);
      return;
    }
    await _added(images, entry, saved);
    if (mounted) _say('Saved as ${_name(saved)}. The original is unchanged.');
  }

  Future<void> _wallpaper(ImageServices images, _Entry entry) async {
    final where = await showDialog<(bool, bool)>(
      context: context,
      builder: (dialog) => SimpleDialog(
        title: const Text('Set as wallpaper'),
        children: [
          for (final (label, value) in const [
            ('Home screen', (true, false)),
            ('Lock screen', (false, true)),
            ('Both', (true, true)),
          ])
            SimpleDialogOption(
              onPressed: () => Navigator.of(dialog).pop(value),
              child: Text(label),
            ),
        ],
      ),
    );
    if (where == null) return;
    final done = await images.platform.setWallpaper(
      entry.reference!,
      home: where.$1,
      lock: where.$2,
    );
    if (mounted) {
      _say(done ? 'Wallpaper set.' : 'This phone would not set the wallpaper.');
    }
  }

  static String _name(Uri reference) => reference.pathSegments.last;

  /// Puts a file PORTA just wrote after [entry] and shows it.
  Future<void> _added(ImageServices images, _Entry entry, Uri saved) async {
    // The device's index has to hear of the new file; elsewhere PORTA looks.
    if (!(await images.loadedLibrary?.device?.rescan() ?? false)) {
      unawaited(images.loadedLibrary?.reload());
    }
    if (!mounted) return;
    final at = _entries.indexOf(entry) + 1;
    setState(
      () => _entries.insert(at, _Entry(FileDetails(name: _name(saved)), saved)),
    );
    _step(at - _index);
  }

  void _changed(_Entry entry) {
    if (!mounted || entry != _entry) return;
    _viewChanged.value++;
    final zoomed = _view?.zoomed ?? false;
    if (zoomed != _zoomed) setState(() => _zoomed = zoomed);
  }

  void _step(int direction) {
    final next = _index + direction;
    if (next < 0 || next >= _entries.length) return;
    unawaited(
      _pages.animateToPage(
        next,
        duration: MediaQuery.disableAnimationsOf(context)
            ? const Duration(milliseconds: 1)
            : PortaMotion.standard,
        curve: PortaMotion.enter,
      ),
    );
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowRight) {
      _step(1);
    } else if (key == LogicalKeyboardKey.arrowLeft) {
      _step(-1);
    } else if (key == LogicalKeyboardKey.equal ||
        key == LogicalKeyboardKey.add ||
        key == LogicalKeyboardKey.numpadAdd) {
      _view?.zoomBy(1.5);
    } else if (key == LogicalKeyboardKey.minus ||
        key == LogicalKeyboardKey.numpadSubtract) {
      _view?.zoomBy(1 / 1.5);
    } else if (key == LogicalKeyboardKey.keyR) {
      _view?.rotate(1);
    } else if (key == LogicalKeyboardKey.digit0) {
      _view?.fit();
    } else if (key == LogicalKeyboardKey.escape) {
      unawaited(Navigator.of(context).maybePop());
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  void _say(String message) => showMessage(context, message);

  // Actions -------------------------------------------------------------------

  /// The shared file actions for the page in view.
  FileActions _fileActions(ImageServices images, _Entry entry) {
    final actions = fileActions(
      context,
      [entry.file!],
      FileActionHost(
        library: images.loadedLibrary?.library,
        bin: images.bin,
        onLocate: images.onLocate,
        noun: _other(entry, current: true) == null ? 'image' : 'clip',
        keepsType: true,
        known: () => [
          for (final item in images.loadedLibrary?.items ?? const <ImageItem>[])
            item.file,
        ],
        onChanged: () => _reload(images),
        onMoved: (_, to) {
          if (!mounted) return;
          setState(() {
            entry
              ..details = to.details
              ..reference = to.reference;
          });
        },
      ),
    );
    for (final leaves in const [FileAction.delete, FileAction.haven]) {
      if (actions[leaves] case final run?) {
        actions[leaves] = () async {
          final gone = await run();
          if (gone) _leave(entry);
          return gone;
        };
      }
    }
    return actions;
  }

  Widget? _other(_Entry entry, {required bool current}) => switch (entry.file) {
    final file? => widget.otherPage?.call(
      file,
      current: current,
      controls: _controls && !_dragging,
      onTap: _toggleControls,
    ),
    null => null,
  };

  /// A copy or an edit of a moving picture would keep one frame of it.
  bool _moves(_Entry entry) =>
      entry.format == ImageFormat.gif || (entry.loaded?.animated ?? false);

  /// Opens the editor. What it saves is a new file, which becomes the next
  /// page and is shown.
  Future<void> _edit(ImageServices images, _Entry entry) async {
    final reduced = entry.loaded!.reduced;
    final saved = await Navigator.of(context).push<Uri>(
      MaterialPageRoute(
        builder: (_) => ImageEditorScreen(
          file: entry.file!,
          format: entry.format!,
          image: entry.loaded!.provider,
          platform: images.platform,
        ),
      ),
    );
    if (saved == null) return;
    await _added(images, entry, saved);
    if (!mounted) return;
    _say(
      reduced
          ? 'Saved as ${_name(saved)}, up to 4096 pixels wide or high. The original is unchanged.'
          : 'Saved as ${_name(saved)}. The original is unchanged.',
    );
  }

  void _reload(ImageServices images) {
    unawaited(images.loadedLibrary?.reload());
    widget.onDeleted?.call();
  }

  /// Goes on without a file that was deleted or moved into Haven.
  void _leave(_Entry entry) {
    if (!mounted) return;
    if (_entries.length == 1) {
      Navigator.of(context).pop();
      return;
    }
    // The next picture takes its place, or the one before when it was last.
    final last = _index == _entries.length - 1;
    setState(() {
      _entries.remove(entry);
      if (last) _index = _entries.length - 1;
      _zoomed = false;
    });
  }

  void _information() {
    final entry = _entry;
    final reference = entry.reference;
    final taken = reference == null
        ? null
        : ImageScope.read(context)?.loadedLibrary?.item(reference)?.taken;
    unawaited(
      showFileInformation(
        context,
        entry.details,
        format: entry.format?.label ?? 'Unknown',
        facts: [
          if (entry.loaded case final image?) ...[
            (
              'Dimensions',
              // A drawing has no size in pixels, only the one it was drawn at.
              entry.format == ImageFormat.svg
                  ? 'A drawing, sharp at any size'
                  : '${image.width} × ${image.height} pixels',
            ),
            if (image.reduced) ('Display', 'Shown at reduced resolution'),
            if (image.note case final note?) ('Shown', note),
            if (image.exif.orientationLabel case final label?)
              ('Orientation', '$label (EXIF, shown upright)'),
            if (image.exif.dateLabel case final date?)
              ('Camera date', date)
            else if (taken != null)
              ('Camera date', dateTimeLabel(taken)),
          ],
          (
            'Rotation',
            switch (entry.view.currentState?.quarterTurns ?? 0) {
              0 => 'None. Rotating only changes the view, never the file.',
              final turns =>
                '${turns * 90}° in this view only; the file is unchanged.',
            },
          ),
        ],
      ),
    );
  }

  // Closing by dragging -------------------------------------------------------

  void _dragged(DragUpdateDetails details) {
    if (_pointers > 1) return;
    setState(() {
      _dragging = true;
      _drag += details.delta.dy;
    });
  }

  void _dragEnded(DragEndDetails details) {
    if (_drag > 110 ||
        (_drag > 20 && details.velocity.pixelsPerSecond.dy > 900)) {
      unawaited(Navigator.of(context).maybePop());
      return;
    }
    _dragCancelled();
  }

  void _dragCancelled() {
    if (_drag == 0 && !_dragging) return;
    setState(() {
      _dragging = false;
      _drag = 0;
    });
  }

  // Layout --------------------------------------------------------------------

  Widget _stage() => Listener(
    onPointerDown: (_) => _countPointers(1),
    onPointerUp: (_) => _countPointers(-1),
    onPointerCancel: (_) => _countPointers(-1),
    child: GestureDetector(
      supportedDevices: const {PointerDeviceKind.touch},
      onVerticalDragUpdate: _zoomed ? null : _dragged,
      onVerticalDragEnd: _zoomed ? null : _dragEnded,
      onVerticalDragCancel: _zoomed ? null : _dragCancelled,
      child: AnimatedSlide(
        // Follows the finger at once and eases back when let go.
        duration: _dragging
            ? Duration.zero
            : PortaMotion.of(context, PortaMotion.quick),
        offset: Offset(
          0,
          _drag.clamp(0, double.infinity) / MediaQuery.sizeOf(context).height,
        ),
        child: PageView.builder(
          controller: _pages,
          // While zoomed or pinching, movement belongs to the picture.
          physics: _zoomed || _pointers > 1
              ? const NeverScrollableScrollPhysics()
              : null,
          // Keeps one page ready on each side; the others are let go.
          allowImplicitScrolling: true,
          itemCount: _entries.length,
          onPageChanged: (index) => setState(() {
            _index = index;
            _zoomed = false;
          }),
          itemBuilder: (context, index) {
            final entry = _entries[index];
            final other = _other(entry, current: index == _index);
            if (other != null) {
              return KeyedSubtree(key: ObjectKey(entry), child: other);
            }
            return _ImagePage(
              key: ObjectKey(entry),
              entry: entry,
              current: index == _index,
              onTap: _toggleControls,
              onChanged: () => _changed(entry),
            );
          },
        ),
      ),
    ),
  );

  void _countPointers(int change) {
    final before = _pointers;
    _pointers = (_pointers + change).clamp(0, 10);
    if ((before > 1) != (_pointers > 1)) setState(() {});
  }

  /// When the picture in view was taken, from the camera or its name. When a
  /// file was last changed is not that.
  DateTime? _dateOf(_Entry entry) {
    final reference = entry.reference;
    final item = reference == null
        ? null
        : ImageScope.read(context)?.loadedLibrary?.item(reference);
    return item?.taken ?? dateFromName(entry.details.name);
  }

  Widget _topBar() {
    final entry = _entry;
    final date = _dateOf(entry);
    return Material(
      color: _shade,
      child: SafeArea(
        bottom: false,
        // Grows with large text instead of cutting the two lines off.
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: kToolbarHeight),
          child: Row(
            children: [
              const BackButton(),
              Expanded(
                child: ValueListenableBuilder(
                  valueListenable: _viewChanged,
                  builder: (context, _, _) => Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        date == null ? entry.details.name : dateTimeLabel(date),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      Text(
                        [
                          if (date != null) entry.details.name,
                          if (_entries.length > 1)
                            '${_index + 1} of ${_entries.length}',
                          ?entry.format?.label,
                          if (entry.loaded?.note != null) 'Preview',
                          if (entry.loaded case final image?
                              when entry.format != ImageFormat.svg)
                            '${image.width} × ${image.height}',
                          if (entry.details.byteLength != null)
                            entry.details.sizeLabel,
                        ].join('  ·  '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 12),
            ],
          ),
        ),
      ),
    );
  }

  Widget _bottomBar(BuildContext context) {
    final images = ImageScope.of(context);
    final library = images.loadedLibrary?.library;
    final entry = _entry;
    final file = entry.file;
    final wide = MediaQuery.sizeOf(context).width >= 700;
    // A clip has its own controls; zoom and rotation are for pictures.
    final picture = _other(entry, current: true) == null;
    final actions = file == null
        ? const <FileAction, Future<bool> Function()>{}
        : _fileActions(images, entry);
    // The rest have a button in the bar.
    final inMenu = inOrder({
      for (final MapEntry(:key, :value) in actions.entries)
        if (!const {
          FileAction.share,
          FileAction.favorite,
          FileAction.unfavorite,
          FileAction.info,
          FileAction.delete,
        }.contains(key))
          key: value,
    });
    final saved =
        picture &&
        file != null &&
        FileOperations.canModify(file.reference) &&
        !_moves(entry);
    // Built when the menu opens, so it knows whether the picture has loaded.
    List<PopupMenuEntry<VoidCallback>> extras() => [
      if (saved)
        PopupMenuItem<VoidCallback>(
          enabled: entry.loaded != null,
          value: () => unawaited(_saveCopy(images, entry)),
          child: const Text('Save a copy…'),
        ),
      if (picture &&
          images.platform.android &&
          file != null &&
          !formatsPortaReads.contains(entry.format))
        PopupMenuItem<VoidCallback>(
          value: () => unawaited(_wallpaper(images, entry)),
          child: const Text('Set as wallpaper'),
        ),
      if (_entries.length > 1)
        PopupMenuItem<VoidCallback>(
          value: _startShow,
          child: const Text('Slideshow'),
        ),
    ];
    return Material(
      color: _shade,
      child: SafeArea(
        top: false,
        child: ValueListenableBuilder(
          valueListenable: _viewChanged,
          builder: (context, _, _) {
            final view = _view;
            final scale = view?.scale ?? 1.0;
            final shown = view != null;
            final zoomOut = shown && scale > ZoomableImage.minScale
                ? () => _view?.zoomBy(1 / 1.5)
                : null;
            final zoomIn = shown && scale < ZoomableImage.maxScale
                ? () => _view?.zoomBy(1.5)
                : null;
            return Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                if (actions[FileAction.share] case final share?)
                  IconButton(
                    tooltip: 'Share',
                    icon: const Icon(Icons.share_outlined),
                    onPressed: () => unawaited(share()),
                  ),
                if (file != null && library != null)
                  ListenableBuilder(
                    listenable: library,
                    builder: (context, _) {
                      final marked = library.isFavorite(file);
                      return IconButton(
                        tooltip: marked
                            ? 'Remove from Favorites'
                            : 'Add to Favorites',
                        icon: AnimatedSwitcher(
                          duration: PortaMotion.of(context, PortaMotion.quick),
                          transitionBuilder: (child, animation) =>
                              ScaleTransition(scale: animation, child: child),
                          child: Icon(
                            marked ? Icons.star : Icons.star_outline,
                            key: ValueKey(marked),
                          ),
                        ),
                        onPressed: () => unawaited(
                          markFavorite(
                            context,
                            [file],
                            library,
                            include: !marked,
                          ),
                        ),
                      );
                    },
                  ),
                if (picture && wide) ...[
                  IconButton(
                    tooltip: 'Zoom out',
                    icon: const Icon(Icons.remove),
                    onPressed: zoomOut,
                  ),
                  TextButton(
                    onPressed: shown ? () => _view?.fit() : null,
                    child: Text(
                      '${(scale * 100).round()}%',
                      semanticsLabel:
                          'Fit to screen, now ${(scale * 100).round()} percent',
                    ),
                  ),
                  IconButton(
                    tooltip: 'Zoom in',
                    icon: const Icon(Icons.add),
                    onPressed: zoomIn,
                  ),
                ],
                if (picture)
                  IconButton(
                    tooltip: 'Rotate clockwise',
                    icon: const Icon(Icons.rotate_right),
                    onPressed: shown ? () => _view?.rotate(1) : null,
                  ),
                if (picture &&
                    file != null &&
                    FileOperations.canModify(file.reference) &&
                    !_moves(entry))
                  IconButton(
                    tooltip: 'Edit',
                    icon: const Icon(Icons.edit_outlined),
                    onPressed: entry.loaded == null
                        ? null
                        : () => unawaited(_edit(images, entry)),
                  ),
                IconButton(
                  tooltip: 'File information',
                  icon: const Icon(Icons.info_outline),
                  onPressed: _information,
                ),
                if ((picture && !wide) ||
                    inMenu.isNotEmpty ||
                    extras().isNotEmpty)
                  PopupMenuButton<VoidCallback>(
                    tooltip: 'More options',
                    icon: const Icon(Icons.more_horiz),
                    onSelected: (action) => action(),
                    itemBuilder: (_) => [
                      if (picture && !wide) ...[
                        PopupMenuItem(
                          enabled: zoomIn != null,
                          value: () => _view?.zoomBy(1.5),
                          child: const Text('Zoom in'),
                        ),
                        PopupMenuItem(
                          enabled: zoomOut != null,
                          value: () => _view?.zoomBy(1 / 1.5),
                          child: const Text('Zoom out'),
                        ),
                        PopupMenuItem(
                          enabled: zoomOut != null,
                          value: () => _view?.fit(),
                          child: const Text('Fit to screen'),
                        ),
                      ],
                      for (final MapEntry(key: action, value: run) in inMenu)
                        PopupMenuItem(
                          value: () => unawaited(run()),
                          child: Text(action.label),
                        ),
                      ...extras(),
                    ],
                  ),
                if (actions[FileAction.delete] case final delete?)
                  IconButton(
                    tooltip: 'Delete…',
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () => unawaited(delete()),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _cover(_Entry entry) => switch (entry.file) {
    final file? =>
      widget.otherCover?.call(file) ??
          ImageThumbnail(key: ObjectKey(entry), file: file),
    null => const ColoredBox(color: Colors.black),
  };

  Widget _sideButton(int direction) {
    final next = _index + direction;
    if (next < 0 || next >= _entries.length) return const SizedBox.shrink();
    return Align(
      alignment: direction < 0 ? Alignment.centerLeft : Alignment.centerRight,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: IconButton.filledTonal(
          tooltip: direction < 0 ? 'Previous image' : 'Next image',
          onPressed: () => _step(direction),
          icon: Icon(direction < 0 ? Icons.chevron_left : Icons.chevron_right),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final wide = size.width >= 700;
    // Picture-in-picture leaves room for the picture only.
    final tiny = size.shortestSide < 200;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: portaSystemBars(Brightness.dark),
      child: Theme(
        data: _dark,
        child: Focus(
          focusNode: _focus,
          autofocus: true,
          onKeyEvent: _key,
          child: Scaffold(
            backgroundColor: Colors.black,
            body: KeepAwake(
              enabled: _show != null,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  _stage(),
                  if (_controls && !_dragging && !tiny) ...[
                    if (wide) ...[_sideButton(-1), _sideButton(1)],
                    Align(alignment: Alignment.topCenter, child: _topBar()),
                    Align(
                      alignment: Alignment.bottomCenter,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          // A clip's own time bar sits where the strip would.
                          if (_entries.length > 1 &&
                              size.height >= 500 &&
                              _other(_entry, current: false) == null)
                            _Filmstrip(
                              count: _entries.length,
                              index: _index,
                              cover: (index) => _cover(_entries[index]),
                              onTap: _pages.jumpToPage,
                            ),
                          Builder(builder: _bottomBar),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Small pictures of what is beside the one in view, which stays in the
/// middle. A tap goes to one.
class _Filmstrip extends StatefulWidget {
  const _Filmstrip({
    required this.count,
    required this.index,
    required this.cover,
    required this.onTap,
  });

  final int count;
  final int index;
  final Widget Function(int index) cover;
  final ValueChanged<int> onTap;

  @override
  State<_Filmstrip> createState() => _FilmstripState();
}

class _FilmstripState extends State<_Filmstrip> {
  // Wide enough to tap.
  static const _width = 48.0;

  late final _scroll = ScrollController(
    initialScrollOffset: widget.index * _width,
  );

  @override
  void didUpdateWidget(_Filmstrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index == widget.index || !_scroll.hasClients) return;
    final to = widget.index * _width;
    if (MediaQuery.disableAnimationsOf(context)) {
      _scroll.jumpTo(to);
    } else {
      unawaited(
        _scroll.animateTo(
          to,
          duration: PortaMotion.standard,
          curve: PortaMotion.enter,
        ),
      );
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 56,
    child: LayoutBuilder(
      builder: (context, bounds) => ListView.builder(
        key: const ValueKey('filmstrip'),
        controller: _scroll,
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(
          horizontal: (bounds.maxWidth - _width) / 2,
        ),
        itemExtent: _width,
        itemCount: widget.count,
        itemBuilder: (context, index) => Semantics(
          container: true,
          button: true,
          selected: index == widget.index,
          label: 'Show ${index + 1} of ${widget.count}',
          onTap: () => widget.onTap(index),
          excludeSemantics: true,
          child: GestureDetector(
            onTap: () => widget.onTap(index),
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 1, vertical: 4),
              foregroundDecoration: index == widget.index
                  ? BoxDecoration(
                      border: Border.all(color: Colors.white, width: 2),
                      borderRadius: BorderRadius.circular(6),
                    )
                  : null,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(borderRadius: BorderRadius.circular(6)),
              child: widget.cover(index),
            ),
          ),
        ),
      ),
    ),
  );
}

/// Opens one file while its page is near the screen, and lets it go after.
class _ImagePage extends StatefulWidget {
  const _ImagePage({
    super.key,
    required this.entry,
    required this.current,
    required this.onTap,
    required this.onChanged,
  });

  final _Entry entry;
  final bool current;
  final VoidCallback onTap;
  final VoidCallback onChanged;

  @override
  State<_ImagePage> createState() => _ImagePageState();
}

class _ImagePageState extends State<_ImagePage> {
  SelectedFile? _opened;
  ViewerImage? _image;
  ImageOpenProblem? _problem;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(_ImagePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Back beside the current page, the full-size picture is let go.
    if (oldWidget.current && !widget.current) {
      final image = _image;
      if (image != null && image.preview != image.provider) {
        unawaited(image.provider.evict());
      }
    }
  }

  Future<void> _load() async {
    final entry = widget.entry;
    try {
      var file = entry.opened;
      if (file == null) {
        final reference = entry.reference;
        final opened = reference == null
            ? null
            : await reopenFile(reference, entry.details);
        if (!mounted) {
          await _release(opened);
          return;
        }
        file = _opened = opened;
        if (file == null) throw ImageOpenProblem.inaccessible;
      }
      var format = entry.format;
      if (format == null) {
        final route = await routeFile(file);
        if (!mounted) return;
        if (route is! ImageRoute) {
          throw route is MetadataRoute && route.issue == FileIssue.inaccessible
              ? ImageOpenProblem.inaccessible
              : route is MetadataRoute && route.issue == FileIssue.empty
              ? ImageOpenProblem.empty
              : ImageOpenProblem.unknown;
        }
        entry.format = format = route.format;
      }
      final image = await loadViewerImage(file, format);
      if (!mounted) return;
      entry.loaded = image;
      setState(() => _image = image);
    } on ImageOpenProblem catch (problem) {
      if (mounted) setState(() => _problem = problem);
    } on Exception {
      if (mounted) setState(() => _problem = ImageOpenProblem.inaccessible);
    }
    // The bars read this page's state once it has been built.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onChanged();
    });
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
    final image = _image;
    if (image != null) {
      unawaited(image.provider.evict());
      unawaited(image.preview.evict());
    }
    widget.entry.loaded = null;
    unawaited(_release(_opened));
    super.dispose();
  }

  Widget _error(ImageOpenProblem problem) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTap: widget.onTap,
    child: ViewerStatus.error(problem.message),
  );

  @override
  Widget build(BuildContext context) {
    final entry = widget.entry;
    if (_problem case final problem?) return _error(problem);
    final file = entry.file;
    // A tap counts while the picture is still being read, too.
    final waiting = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      child: file == null
          ? const ViewerStatus.loading('Loading image…')
          : ImageThumbnail(file: file, fit: BoxFit.contain, plain: true),
    );
    final image = _image;
    if (image == null) return waiting;
    return ZoomableImage(
      key: entry.view,
      image: widget.current ? image.provider : image.preview,
      semanticLabel: entry.details.name,
      placeholder: waiting,
      onTap: widget.onTap,
      onChanged: widget.onChanged,
      errorBuilder: (_, _, _) => _error(decodeProblem(entry.format!)),
    );
  }
}
