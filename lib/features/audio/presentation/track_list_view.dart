import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../shared/brisk_library.dart';
import '../../../shared/quick_return_header.dart';
import '../../../shared/dock_insets.dart';
import '../../../shared/library_floating_header.dart';
import '../../files/file_sharing.dart' show canShareFiles, shareFiles;
import '../../haven/haven_scope.dart';
import '../audio_services.dart';
import '../domain/audio_groups.dart';
import '../domain/audio_track.dart';
import '../playback/audio_controller.dart';
import 'audio_common.dart';
import 'track_file_actions.dart' show deleteTrackFiles, moveTracksToHaven;
import 'now_playing_screen.dart' show showTrackInfo;

enum TrackSort {
  original('Default order'),
  title('Title'),
  filename('Filename'),
  artist('Artist'),
  album('Album'),
  trackNumber('Disc and track number'),
  year('Release year'),
  duration('Duration'),
  added('Date added'),
  modified('Date modified'),
  size('Size'),
  format('Format'),
  plays('Play count');

  const TrackSort(this.label);
  final String label;

  /// Whether the usual way to read this order is the big end first: newest,
  /// most played. Picking it starts there.
  bool get startsDescending =>
      this == added || this == modified || this == plays;

  /// What ascending and descending mean for this order, in plain words.
  (String, String) get directions => switch (this) {
    added || modified => ('Oldest first', 'Newest first'),
    year => ('Oldest first', 'Newest first'),
    size || duration => ('Smallest first', 'Largest first'),
    plays => ('Fewest first', 'Most first'),
    trackNumber || original => ('First to last', 'Last to first'),
    _ => ('A to Z', 'Z to A'),
  };
}

/// Sorts [tracks] by [sort]. Missing values sort last in either direction.
List<AudioTrack> sortTracks(
  List<AudioTrack> tracks,
  TrackSort sort, {
  bool descending = false,
  AudioServices? audio,
}) {
  if (sort == TrackSort.original) {
    return descending ? tracks.reversed.toList() : [...tracks];
  }
  int compareNullable<T extends Comparable<Object>>(T? a, T? b) {
    if (a == null && b == null) return 0;
    if (a == null) return 1;
    if (b == null) return -1;
    return descending ? b.compareTo(a) : a.compareTo(b);
  }

  int compareWords(String a, String b) =>
      descending ? compareText(b, a) : compareText(a, b);

  final store = audio?.store;
  final Comparator<AudioTrack> compare = switch (sort) {
    TrackSort.original => (a, b) => 0,
    TrackSort.title => (a, b) => compareWords(a.title, b.title),
    TrackSort.filename => (a, b) => compareWords(a.filename, b.filename),
    TrackSort.artist => (a, b) => compareWords(a.artist, b.artist),
    TrackSort.album => (a, b) {
      final album = compareWords(a.album, b.album);
      return album != 0 ? album : compareAlbumOrder(a, b);
    },
    TrackSort.trackNumber => (
      a,
      b,
    ) => descending ? compareAlbumOrder(b, a) : compareAlbumOrder(a, b),
    TrackSort.year => (a, b) => compareNullable(a.tags.year, b.tags.year),
    TrackSort.duration => (a, b) => compareNullable(a.duration, b.duration),
    TrackSort.added => (a, b) => compareNullable(
      store?.entry(a.reference)?.seen,
      store?.entry(b.reference)?.seen,
    ),
    TrackSort.modified => (a, b) => compareNullable(a.modified, b.modified),
    TrackSort.size => (a, b) => compareNullable(
      a.details.byteLength,
      b.details.byteLength,
    ),
    TrackSort.format => (a, b) => compareNullable(a.format, b.format),
    TrackSort.plays => (a, b) => compareNullable(
      store?.entry(a.reference)?.plays,
      store?.entry(b.reference)?.plays,
    ),
  };
  // Ties fall back to the title and then the file, so the order is stable
  // across rebuilds and restarts.
  return [...tracks]..sort((a, b) {
    final result = compare(a, b);
    if (result != 0) return result;
    final title = compareText(a.title, b.title);
    return title != 0
        ? title
        : a.reference.toString().compareTo(b.reference.toString());
  });
}

class TrackFilter {
  const TrackFilter({
    this.formats = const {},
    this.favoritesOnly = false,
    this.longFormOnly = false,
    this.unplayedOnly = false,
    this.recentOnly = false,
  });

  /// How far back "new" reaches.
  static const recentDays = 30;

  final Set<String> formats;
  final bool favoritesOnly;
  final bool longFormOnly;

  /// Tracks PORTA has not counted a listen for.
  final bool unplayedOnly;

  /// Tracks whose file changed in the last [recentDays] days.
  final bool recentOnly;

  bool get active =>
      formats.isNotEmpty ||
      favoritesOnly ||
      longFormOnly ||
      unplayedOnly ||
      recentOnly;

  /// How many separate filters are on, for the badge on the filter button.
  int get count =>
      (formats.isEmpty ? 0 : 1) +
      (favoritesOnly ? 1 : 0) +
      (longFormOnly ? 1 : 0) +
      (unplayedOnly ? 1 : 0) +
      (recentOnly ? 1 : 0);

  TrackFilter copyWith({
    Set<String>? formats,
    bool? favoritesOnly,
    bool? longFormOnly,
    bool? unplayedOnly,
    bool? recentOnly,
  }) => TrackFilter(
    formats: formats ?? this.formats,
    favoritesOnly: favoritesOnly ?? this.favoritesOnly,
    longFormOnly: longFormOnly ?? this.longFormOnly,
    unplayedOnly: unplayedOnly ?? this.unplayedOnly,
    recentOnly: recentOnly ?? this.recentOnly,
  );

  bool accepts(AudioTrack track, AudioServices audio, {DateTime? now}) =>
      (formats.isEmpty || formats.contains(track.format)) &&
      (!favoritesOnly || isFavorite(audio, track)) &&
      (!longFormOnly ||
          (track.duration != null && track.duration! >= longFormDuration)) &&
      (!unplayedOnly ||
          (audio.store.entry(track.reference)?.plays ?? 0) == 0) &&
      (!recentOnly ||
          (track.modified != null &&
              (now ?? DateTime.now()).difference(track.modified!) <=
                  const Duration(days: recentDays)));
}

/// Actions available for a selection of tracks.
class TrackBatchAction {
  const TrackBatchAction(this.icon, this.label, this.onSelected);

  final IconData icon;
  final String label;
  final Future<void> Function(List<AudioTrack> tracks) onSelected;
}

/// Coordinates selection-mode Back handling with [AudioWorkspaceScreen] and
/// ignores post-frame cleanup callbacks after the workspace disposes.
class AudioBackController extends ValueNotifier<VoidCallback?> {
  AudioBackController() : super(null);

  bool _disposed = false;

  void setActive(VoidCallback? callback) {
    if (!_disposed && value != callback) value = callback;
  }

  void clearIf(VoidCallback callback) {
    if (!_disposed && value == callback) value = null;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// Allows [AudioWorkspaceScreen] to coordinate selection-mode Back presses
/// with Explore Back navigation in one [PopScope].
class AudioBackHost extends InheritedWidget {
  const AudioBackHost({
    super.key,
    required this.selectionBack,
    required super.child,
  });

  final AudioBackController selectionBack;

  static AudioBackHost? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AudioBackHost>();

  @override
  bool updateShouldNotify(AudioBackHost oldWidget) =>
      selectionBack != oldWidget.selectionBack;
}

/// A lazily built list of tracks with play, shuffle, sorting, filtering and
/// multi-selection. Used by every track collection in Audio.
class TrackListView extends StatefulWidget {
  const TrackListView({
    super.key,
    required this.tracks,
    required this.storageKey,
    this.sortKey,
    this.header,
    this.detailOf,
    this.emptyMessage = 'No audio here yet.',
    this.emptyAction,
    this.sorts = const [
      TrackSort.title,
      TrackSort.artist,
      TrackSort.album,
      TrackSort.year,
      TrackSort.duration,
      TrackSort.added,
      TrackSort.modified,
      TrackSort.size,
      TrackSort.format,
      TrackSort.plays,
      TrackSort.filename,
    ],
    this.initialSort = TrackSort.title,
    this.initialDescending = false,
    this.style = TrackRowStyle.music,
    this.numbered = false,
    this.sectionOf,
    this.trackActions,
    this.batchActions = const [],
    this.showAlbum = true,
    this.filterable = true,
    this.onOpenAlbum,
    this.onOpenArtist,
    this.trailingSliver,
    this.usePrimaryScroll = false,
    this.active = true,
    this.queueSourceLabel,
  });

  final List<AudioTrack> tracks;

  /// Identifies this list in session scroll memory.
  final String storageKey;

  /// Names this list's saved sort, which persists across restarts. Lists of
  /// the same kind share a key, so every album uses one album-track sort.
  final String? sortKey;

  /// Context name shown in Queue when playback starts from this list.
  final String? queueSourceLabel;
  final Widget? header;

  /// Extra text for a row, such as "24 plays" in Most played.
  final String? Function(AudioTrack track)? detailOf;
  final String emptyMessage;
  final Widget? emptyAction;
  final List<TrackSort> sorts;
  final TrackSort initialSort;
  final bool initialDescending;
  final TrackRowStyle style;

  /// Shows track numbers instead of artwork, for albums.
  final bool numbered;

  /// Groups rows under headings such as "Disc 2".
  final String? Function(AudioTrack track)? sectionOf;
  final List<TrackAction> Function(AudioTrack track, int index)? trackActions;
  final List<TrackBatchAction> batchActions;
  final bool showAlbum;
  final bool filterable;
  final void Function(AudioTrack track)? onOpenAlbum;
  final void Function(AudioTrack track)? onOpenArtist;
  final Widget? trailingSliver;
  final bool usePrimaryScroll;
  final bool active;

  @override
  State<TrackListView> createState() => _TrackListViewState();
}

class _TrackListViewState extends State<TrackListView> {
  TrackFilter _filter = const TrackFilter();
  final _selected = <Uri>{};
  bool _selecting = false;
  ScrollController? _scroll;
  AudioBackHost? _backHost;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _backHost = AudioBackHost.maybeOf(context);
    if (!widget.usePrimaryScroll && _scroll == null) {
      final memory = AudioScope.of(context).scrollOffsets;
      final scroll = _scroll = ScrollController(
        initialScrollOffset: memory[widget.storageKey] ?? 0,
      );
      scroll.addListener(() {
        if (scroll.hasClients) memory[widget.storageKey] = scroll.offset;
      });
    }
  }

  @override
  void didUpdateWidget(TrackListView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active && !widget.active && _selecting) {
      _selected.clear();
      _selecting = false;
      final host = _backHost;
      if (host != null) {
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => host.selectionBack.clearIf(_endSelection),
        );
      }
    }
  }

  @override
  void dispose() {
    final host = _backHost;
    if (host != null) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => host.selectionBack.clearIf(_endSelection),
      );
    }
    _scroll?.dispose();
    super.dispose();
  }

  void _syncBackHost() {
    _backHost?.selectionBack.setActive(
      widget.active && _selecting ? _endSelection : null,
    );
  }

  // Without a sort key the choice lasts while this list is open.
  TrackSort? _localSort;
  bool? _localDescending;

  /// The saved sort for [TrackListView.sortKey], or the list's default when
  /// nothing is saved or the saved sort no longer applies to this list.
  (TrackSort, bool) _currentSort(AudioServices audio) {
    final key = widget.sortKey;
    if (key == null) {
      return (
        _localSort ?? widget.initialSort,
        _localDescending ?? widget.initialDescending,
      );
    }
    final saved = audio.store.sortFor(key);
    final sort = TrackSort.values.asNameMap()[saved?.$1];
    if (sort == null ||
        !(widget.sorts.contains(sort) || sort == widget.initialSort)) {
      return (widget.initialSort, widget.initialDescending);
    }
    return (sort, saved!.$2);
  }

  Future<void> _setSort(
    AudioServices audio,
    TrackSort sort,
    bool descending,
  ) async {
    final key = widget.sortKey;
    if (key == null) {
      setState(() {
        _localSort = sort;
        _localDescending = descending;
      });
      return;
    }
    await runAudioAction(
      context,
      () => audio.store.setSort(key, sort.name, descending),
    );
  }

  List<AudioTrack> _visible(AudioServices audio) {
    final filtered = _filter.active
        ? widget.tracks.where((track) => _filter.accepts(track, audio)).toList()
        : widget.tracks;
    final (sort, descending) = _currentSort(audio);
    return sortTracks(filtered, sort, descending: descending, audio: audio);
  }

  void _toggle(AudioTrack track) {
    setState(() {
      if (!_selected.remove(track.reference)) _selected.add(track.reference);
      if (_selected.isEmpty) _selecting = false;
    });
    _syncBackHost();
  }

  void _endSelection() {
    setState(() {
      _selected.clear();
      _selecting = false;
    });
    _syncBackHost();
  }

  List<AudioTrack> _selection(List<AudioTrack> visible) => [
    for (final track in visible)
      if (_selected.contains(track.reference)) track,
  ];

  @override
  Widget build(BuildContext context) {
    final audio = AudioScope.of(context);
    final visible = _visible(audio);
    final controller = audio.controller;
    final scrollView = CustomScrollView(
      key: widget.usePrimaryScroll ? PageStorageKey(widget.storageKey) : null,
      controller: widget.usePrimaryScroll ? null : _scroll,
      slivers: [
        if (widget.header case final header?) SliverToBoxAdapter(child: header),
        // Selection stays reachable at every scroll position. Otherwise the
        // controls leave with the list and come back the moment it is scrolled
        // the other way, as far as the finger moves and no further.
        if (inFloatingLibrary(context))
          // In the Library the tabs, filters and these controls float over
          // the list, each moving on its own; the list only leaves room.
          LibraryTabTop(
            selecting: _selecting,
            row: _selecting
                ? _selectionBar(context, audio, visible)
                : _actions(context, audio, visible),
          )
        else if (_selecting)
          PinnedHeaderSliver(child: _selectionBar(context, audio, visible))
        else
          SliverQuickReturnHeader(
            child: Material(
              color: Theme.of(context).colorScheme.surface,
              child: _actions(context, audio, visible),
            ),
          ),
        if (visible.isEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Column(
                children: [
                  Text(
                    _filter.active
                        ? 'No tracks match these filters.'
                        : widget.emptyMessage,
                    textAlign: TextAlign.center,
                  ),
                  if (_filter.active)
                    TextButton(
                      onPressed: () =>
                          setState(() => _filter = const TrackFilter()),
                      child: const Text('Clear filters'),
                    )
                  else
                    ?widget.emptyAction,
                ],
              ),
            ),
          )
        else
          SliverList.builder(
            itemCount: visible.length,
            itemBuilder: (context, index) {
              final track = visible[index];
              final section = widget.sectionOf?.call(track);
              final previous = index == 0
                  ? null
                  : widget.sectionOf?.call(visible[index - 1]);
              final tile = TrackTile(
                track: track,
                detail: widget.detailOf?.call(track),
                dense: audio.store.compactList,
                style: widget.style,
                showAlbum: widget.showAlbum,
                leadingNumber: widget.numbered ? track.tags.track : null,
                selected: _selecting
                    ? _selected.contains(track.reference)
                    : null,
                onTap: _selecting
                    ? () => _toggle(track)
                    : () => controller.playTracks(
                        visible,
                        start: index,
                        sourceLabel: widget.queueSourceLabel,
                      ),
                onLongPress: () {
                  setState(() {
                    _selecting = true;
                    _selected.add(track.reference);
                  });
                  _syncBackHost();
                },
                onMenu: () => showTrackActions(
                  context,
                  track,
                  extra: widget.trackActions?.call(track, index) ?? const [],
                  onShowInfo: (track) => showTrackInfo(context, track),
                  onOpenAlbum: widget.onOpenAlbum,
                  onOpenArtist: widget.onOpenArtist,
                  onPlayFromHere: () => controller.playTracks(
                    visible,
                    start: index,
                    sourceLabel: widget.queueSourceLabel,
                  ),
                ),
              );
              if (section == null || section == previous) return tile;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
                    child: Text(
                      section,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  ),
                  tile,
                ],
              );
            },
          ),
        ?widget.trailingSliver,
        SliverToBoxAdapter(
          child: SizedBox(height: 24 + bottomOverlayClearance(context)),
        ),
      ],
    );
    if (_backHost != null) return scrollView;
    return PopScope(
      // Back leaves selection mode before it leaves the screen.
      canPop: !_selecting,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && _selecting) _endSelection();
      },
      child: scrollView,
    );
  }

  /// Play all, Shuffle, the count, sort, filter and select in one row that
  /// fits a 360-pixel phone. The count gives way first on narrow screens.
  Widget _actions(
    BuildContext context,
    AudioServices audio,
    List<AudioTrack> visible,
  ) {
    final controller = audio.controller;
    final colors = Theme.of(context).colorScheme;
    final (sort, descending) = _currentSort(audio);
    const compact = VisualDensity.compact;
    return BriskLibraryListControls(
      // With a filter on, the count says how much of the list is showing.
      title: _filter.active
          ? '${visible.length} of ${countLabel(widget.tracks.length, 'track')}'
          : countLabel(visible.length, 'track'),
      actions: [
        FilledButton.icon(
          onPressed: visible.isEmpty
              ? null
              : () => controller.playTracks(
                  visible,
                  sourceLabel: widget.queueSourceLabel,
                ),
          style: FilledButton.styleFrom(
            visualDensity: compact,
            padding: const EdgeInsets.symmetric(horizontal: 14),
          ),
          icon: const Icon(Icons.play_arrow_rounded),
          label: const Text('Play all'),
        ),
        IconButton(
          tooltip: 'Shuffle all',
          visualDensity: compact,
          onPressed: visible.isEmpty
              ? null
              : () => controller.playTracks(
                  visible,
                  shuffle: true,
                  sourceLabel: widget.queueSourceLabel,
                ),
          icon: const Icon(Icons.shuffle),
        ),
        if (widget.sorts.isNotEmpty)
          IconButton(
            tooltip: 'Sort: ${sort.label}${descending ? ', descending' : ''}',
            visualDensity: compact,
            // A list in another order than its own default is marked, like
            // a filter that is on.
            isSelected:
                sort != widget.initialSort ||
                descending != widget.initialDescending,
            icon: const Icon(Icons.sort),
            selectedIcon: Icon(Icons.sort, color: colors.primary),
            onPressed: () => _chooseSort(context, audio, sort, descending),
          ),
        if (widget.filterable)
          IconButton(
            tooltip: _filter.active ? 'Filter: ${_filter.count} on' : 'Filter',
            visualDensity: compact,
            isSelected: _filter.active,
            icon: const Icon(Icons.filter_list),
            selectedIcon: Badge.count(
              count: _filter.count,
              child: Icon(Icons.filter_list_alt, color: colors.primary),
            ),
            onPressed: () => _chooseFilter(context, audio),
          ),
        IconButton(
          tooltip: 'Select tracks',
          visualDensity: compact,
          icon: const Icon(Icons.checklist),
          onPressed: visible.isEmpty
              ? null
              : () {
                  setState(() => _selecting = true);
                  _syncBackHost();
                },
        ),
      ],
    );
  }

  Widget _selectionBar(
    BuildContext context,
    AudioServices audio,
    List<AudioTrack> visible,
  ) {
    final selection = _selection(visible);
    final controller = audio.controller;
    final allSelected = selection.length == visible.length;
    Future<void> run(Future<void> Function() action) async {
      await action();
      if (mounted) _endSelection();
    }

    final actions = <TrackBatchAction>[
      TrackBatchAction(
        Icons.play_arrow_rounded,
        'Play selected',
        (tracks) =>
            controller.playTracks(tracks, sourceLabel: widget.queueSourceLabel),
      ),
      TrackBatchAction(
        Icons.shuffle_rounded,
        'Shuffle selected',
        (tracks) => controller.playTracks(
          tracks,
          shuffle: true,
          sourceLabel: widget.queueSourceLabel,
        ),
      ),
      TrackBatchAction(Icons.playlist_play, 'Play next', (tracks) async {
        await controller.playNext(tracks);
        if (context.mounted) showAudioMessage(context, 'Playing next.');
      }),
      TrackBatchAction(Icons.queue_music, 'Add to queue', (tracks) async {
        await controller.addToQueue(tracks);
        if (context.mounted) showAudioMessage(context, 'Added to queue.');
      }),
      TrackBatchAction(
        Icons.playlist_add,
        'Add to playlist',
        (tracks) => addToPlaylist(context, tracks),
      ),
      TrackBatchAction(
        Icons.star_outline_rounded,
        'Add to Favorites',
        (tracks) => setFavorite(context, tracks, favorite: true),
      ),
      TrackBatchAction(
        Icons.star_border_purple500_outlined,
        'Remove from Favorites',
        (tracks) => setFavorite(context, tracks, favorite: false),
      ),
      if (canShareFiles)
        TrackBatchAction(Icons.share_outlined, 'Share', (tracks) async {
          final shared = await shareFiles([
            for (final track in tracks) track.reference,
          ]);
          if (!shared && context.mounted) {
            showAudioMessage(
              context,
              'This device could not open the share sheet.',
            );
          }
        }),
      if (HavenScope.read(context) != null)
        TrackBatchAction(Icons.lock_outline, 'Move to Haven', (tracks) async {
          await moveTracksToHaven(context, tracks);
        }),
      TrackBatchAction(Icons.delete_outline, 'Delete…', (tracks) async {
        await deleteTrackFiles(context, tracks);
      }),
      ...widget.batchActions,
    ];
    return Material(
      color: Theme.of(context).colorScheme.surfaceContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 4, 8, 4),
        child: Row(
          children: [
            IconButton(
              tooltip: 'Cancel selection',
              icon: const Icon(Icons.close),
              onPressed: _endSelection,
            ),
            Expanded(
              child: Semantics(
                liveRegion: true,
                child: Text(
                  '${selection.length} selected',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
            ),
            TextButton(
              onPressed: () => setState(() {
                if (allSelected) {
                  _selected.clear();
                } else {
                  _selected.addAll(visible.map((track) => track.reference));
                }
              }),
              // The scope is explicit: every track this list currently shows,
              // after its filters.
              child: Text(
                allSelected ? 'Deselect all' : 'Select all ${visible.length}',
              ),
            ),
            PopupMenuButton<TrackBatchAction>(
              tooltip: 'Actions for selected tracks',
              enabled: selection.isNotEmpty,
              icon: const Icon(Icons.more_vert),
              onSelected: (action) => run(() => action.onSelected(selection)),
              itemBuilder: (_) => [
                for (final action in actions)
                  PopupMenuItem(
                    value: action,
                    child: Row(
                      children: [
                        Icon(action.icon),
                        const SizedBox(width: 12),
                        Flexible(
                          child: Text(
                            action.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _chooseSort(
    BuildContext context,
    AudioServices audio,
    TrackSort current,
    bool descending,
  ) async {
    var sort = current;
    var down = descending;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheet) => StatefulBuilder(
        builder: (sheet, setSheet) {
          void choose(TrackSort next, bool nextDown) {
            setSheet(() {
              sort = next;
              down = nextDown;
            });
            unawaited(_setSort(audio, next, nextDown));
          }

          final (ascending, descendingLabel) = sort.directions;
          return SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(sheet).height * 0.85,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 12, 4),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Sort by',
                            style: Theme.of(sheet).textTheme.titleMedium,
                          ),
                        ),
                        TextButton(
                          onPressed: () => Navigator.pop(sheet),
                          child: const Text('Done'),
                        ),
                      ],
                    ),
                  ),
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      children: [
                        for (final option in {
                          widget.initialSort,
                          ...widget.sorts,
                        })
                          ListTile(
                            dense: true,
                            title: Text(option.label),
                            leading: Icon(
                              option == sort
                                  ? Icons.radio_button_checked
                                  : Icons.radio_button_unchecked,
                            ),
                            selected: option == sort,
                            // The chosen one says which way it runs; tapping
                            // it again turns it around.
                            trailing: option == sort
                                ? Text(down ? descendingLabel : ascending)
                                : null,
                            onTap: () => option == sort
                                ? choose(option, !down)
                                : choose(option, option.startsDescending),
                          ),
                      ],
                    ),
                  ),
                  const Divider(height: 1),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                    child: SegmentedButton<bool>(
                      showSelectedIcon: false,
                      segments: [
                        ButtonSegment(
                          value: false,
                          icon: const Icon(Icons.arrow_upward, size: 18),
                          label: Text(ascending),
                        ),
                        ButtonSegment(
                          value: true,
                          icon: const Icon(Icons.arrow_downward, size: 18),
                          label: Text(descendingLabel),
                        ),
                      ],
                      selected: {down},
                      onSelectionChanged: (value) => choose(sort, value.first),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _chooseFilter(BuildContext context, AudioServices audio) async {
    final formats = {for (final track in widget.tracks) ?track.format}.toList()
      ..sort();
    var draft = _filter;
    final result = await showModalBottomSheet<TrackFilter>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheet) => StatefulBuilder(
        builder: (sheet, setSheet) {
          final matching = widget.tracks
              .where((track) => draft.accepts(track, audio))
              .length;
          Widget toggle(
            String title,
            bool value,
            TrackFilter Function(bool) apply, {
            String? subtitle,
          }) => SwitchListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text(title),
            subtitle: subtitle == null ? null : Text(subtitle),
            value: value,
            onChanged: (next) => setSheet(() => draft = apply(next)),
          );

          return SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(sheet).height * 0.9,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 0),
                    child: Text(
                      'Filter',
                      style: Theme.of(sheet).textTheme.titleMedium,
                    ),
                  ),
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                      children: [
                        toggle(
                          'Favorites only',
                          draft.favoritesOnly,
                          (v) => draft.copyWith(favoritesOnly: v),
                        ),
                        toggle(
                          'Not played yet',
                          draft.unplayedOnly,
                          (v) => draft.copyWith(unplayedOnly: v),
                          subtitle: 'No listen counted by PORTA',
                        ),
                        toggle(
                          'New in the last ${TrackFilter.recentDays} days',
                          draft.recentOnly,
                          (v) => draft.copyWith(recentOnly: v),
                          subtitle: 'By the date the file changed',
                        ),
                        toggle(
                          'Long recordings only',
                          draft.longFormOnly,
                          (v) => draft.copyWith(longFormOnly: v),
                          subtitle: '10 minutes or longer',
                        ),
                        if (formats.length > 1) ...[
                          const SizedBox(height: 8),
                          const Text('Formats'),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final format in formats)
                                FilterChip(
                                  label: Text(format),
                                  selected: draft.formats.contains(format),
                                  onSelected: (selected) => setSheet(() {
                                    final next = {...draft.formats};
                                    selected
                                        ? next.add(format)
                                        : next.remove(format);
                                    draft = draft.copyWith(formats: next);
                                  }),
                                ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
                    child: Row(
                      children: [
                        TextButton(
                          onPressed: draft.active
                              ? () =>
                                    setSheet(() => draft = const TrackFilter())
                              : null,
                          child: const Text('Clear'),
                        ),
                        const Spacer(),
                        FilledButton(
                          // The count follows every change, so the effect is
                          // known before the sheet closes.
                          onPressed: () => Navigator.pop(sheet, draft),
                          child: Text(
                            draft.active
                                ? 'Show ${countLabel(matching, 'track')}'
                                : 'Show all',
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    if (result != null && mounted) setState(() => _filter = result);
  }
}
