import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../media/playback_session.dart';
import '../../media/video_surface.dart';
import '../../files/file_access.dart';
import '../../files/system_file_picker.dart';
import '../audio_services.dart';
import '../data/audio_store.dart';
import '../domain/audio_track.dart';
import '../domain/lyrics.dart';
import '../../media/play_queue.dart';
import '../playback/audio_controller.dart';
import 'audio_common.dart';
import 'equalizer_screen.dart';
import 'queue_screen.dart';

/// Opens Now Playing for the current session. Never starts a new session.
Future<void> openNowPlaying(BuildContext context) =>
    Navigator.of(context).push<void>(
      PageRouteBuilder(
        pageBuilder: (_, _, _) => const NowPlayingScreen(),
        transitionDuration: const Duration(milliseconds: 260),
        reverseTransitionDuration: const Duration(milliseconds: 200),
        transitionsBuilder: (context, animation, _, child) {
          if (MediaQuery.disableAnimationsOf(context)) return child;
          final curve = CurvedAnimation(
            parent: animation,
            curve: Curves.easeOutCubic,
            reverseCurve: Curves.easeInCubic,
          );
          return SlideTransition(
            position: Tween(
              begin: const Offset(0, 0.08),
              end: Offset.zero,
            ).animate(curve),
            child: FadeTransition(opacity: curve, child: child),
          );
        },
      ),
    );

class NowPlayingScreen extends StatefulWidget {
  const NowPlayingScreen({super.key, this.embedded = false});

  /// True when shown as a pane beside other content on wide screens.
  final bool embedded;

  @override
  State<NowPlayingScreen> createState() => _NowPlayingScreenState();
}

class _NowPlayingScreenState extends State<NowPlayingScreen> {
  double? _scrub;
  bool _remaining = false;

  @override
  Widget build(BuildContext context) {
    final audio = AudioScope.of(context);
    final controller = audio.controller;
    return ListenableBuilder(
      listenable: Listenable.merge([
        controller,
        audio.store,
        ?audio.localLibrary,
      ]),
      builder: (context, _) {
        final track = controller.track;
        final body = track == null
            ? const Center(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Text('Nothing is playing. Choose a track in Audio.'),
                ),
              )
            : _content(context, audio, track);
        if (widget.embedded) return body;
        return CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.space): () =>
                unawaited(controller.togglePlay()),
            const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
                unawaited(controller.seekBy(audio.store.skipForward)),
            const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
                unawaited(controller.seekBy(-audio.store.skipBack)),
          },
          child: Focus(
            autofocus: true,
            child: Scaffold(
              appBar: AppBar(
                leading: IconButton(
                  tooltip: 'Collapse',
                  icon: const Icon(Icons.keyboard_arrow_down),
                  onPressed: () => Navigator.maybePop(context),
                ),
                title: const Text('Now Playing'),
                centerTitle: true,
                actions: [
                  IconButton(
                    tooltip: 'Queue',
                    icon: const Icon(Icons.queue_music),
                    onPressed: () => openQueue(context),
                  ),
                  if (track != null) _moreMenu(context, audio, track),
                ],
              ),
              // Collapse uses the button or system Back. A swipe-down gesture
              // would compete with scrolling on small screens.
              body: SafeArea(top: false, child: body),
            ),
          ),
        );
      },
    );
  }

  Widget _content(BuildContext context, AudioServices audio, AudioTrack track) {
    final controller = audio.controller;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final state = controller.state;
    final status = controller.status;
    final longForm = (track.duration ?? state.duration) >= longFormDuration;
    final favorite = isFavorite(audio, track);
    return LayoutBuilder(
      builder: (context, bounds) {
        final wide = bounds.maxWidth >= 720 && bounds.maxHeight < 700;
        // Sized from both dimensions so the controls stay on screen on short
        // phones and the cover does not float in empty space on tall ones.
        final artSize =
            (wide
                    ? bounds.maxHeight - 80
                    : math.min(bounds.maxWidth - 48, bounds.maxHeight * 0.44))
                .clamp(120.0, 380.0);
        final surface = switch (controller.player) {
          final VideoSurfaceSource source => source.surface,
          _ => null,
        };
        final Widget artwork;
        if (track.isVideo) {
          final videoWidth = wide
              ? math.min(bounds.maxWidth * 0.5, 560.0)
              : math.min(bounds.maxWidth - 48, 560.0);
          artwork = GestureDetector(
            onTap: controller.togglePlay,
            child: Semantics(
              label: surface == null
                  ? 'Opening music video'
                  : 'Music video. Tap to play or pause.',
              child: SizedBox(
                width: videoWidth,
                child: AspectRatio(
                  aspectRatio: 16 / 9,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(24),
                    child: surface == null
                        ? const ColoredBox(
                            color: Color(0xFF111111),
                            child: Center(
                              child: CircularProgressIndicator(
                                semanticsLabel: 'Opening music video',
                              ),
                            ),
                          )
                        : Video(
                            controller: surface,
                            controls: NoVideoControls,
                            fit: BoxFit.contain,
                          ),
                  ),
                ),
              ),
            ),
          );
        } else {
          artwork = GestureDetector(
            onTap: () => _enlarge(context, track),
            // Horizontal swipes on the cover change tracks.
            onHorizontalDragEnd: (details) {
              final velocity = details.primaryVelocity ?? 0;
              if (velocity < -400) unawaited(controller.next());
              if (velocity > 400) unawaited(controller.previous());
            },
            child: Semantics(
              label: 'Album artwork. Tap to enlarge, swipe to change track.',
              child: AudioArtwork(track: track, size: artSize, radius: 24),
            ),
          );
        }
        final details = Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Semantics(
                        header: true,
                        child: Text(
                          controller.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.headlineSmall,
                        ),
                      ),
                      if (track.isVideo)
                        const Padding(
                          padding: EdgeInsets.only(top: 4),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: MusicVideoBadge(),
                          ),
                        ),
                      const SizedBox(height: 4),
                      Text(
                        [
                          controller.artist,
                          if (track.tags.album != null) track.album,
                        ].join(' · '),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: colors.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                if (canFavorite(track))
                  IconButton(
                    tooltip: favorite
                        ? 'Remove from Favorites'
                        : 'Add to Favorites',
                    isSelected: favorite,
                    icon: const Icon(Icons.star_outline_rounded),
                    selectedIcon: Icon(
                      Icons.star_rounded,
                      color: colors.primary,
                    ),
                    onPressed: () =>
                        setFavorite(context, [track], favorite: !favorite),
                  ),
              ],
            ),
            if (controller.message case final message?)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Semantics(
                  liveRegion: true,
                  child: Text(message, style: TextStyle(color: colors.error)),
                ),
              ),
            const SizedBox(height: 12),
            _progress(controller, status),
            const SizedBox(height: 4),
            _transport(context, audio, longForm),
            const SizedBox(height: 12),
            _extras(context, audio, track),
          ],
        );
        final content = wide
            ? Row(
                children: [
                  artwork,
                  const SizedBox(width: 32),
                  Expanded(child: details),
                ],
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [artwork, const SizedBox(height: 24), details],
              );
        return Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: wide ? 900 : 480),
              child: content,
            ),
          ),
        );
      },
    );
  }

  Widget _progress(AudioController controller, PlaybackStatus? status) {
    final state = controller.state;
    final duration = state.duration.inMilliseconds.toDouble();
    final seekable = status == PlaybackStatus.ready && duration > 0;
    final position = (_scrub ?? state.position.inMilliseconds.toDouble()).clamp(
      0.0,
      duration > 0 ? duration : 0.0,
    );
    final elapsed = Duration(milliseconds: position.round());
    final remaining = state.duration - elapsed;
    return Column(
      children: [
        if (controller.loading)
          const LinearProgressIndicator(semanticsLabel: 'Opening audio')
        else
          Semantics(
            label: 'Playback position',
            child: Slider(
              value: position,
              max: duration > 0 ? duration : 1,
              secondaryTrackValue: duration > 0
                  ? state.buffer.inMilliseconds.toDouble().clamp(0.0, duration)
                  : null,
              onChanged: seekable
                  ? (value) => setState(() => _scrub = value)
                  : null,
              // One seek when the drag ends, so the engine is not flooded.
              onChangeEnd: seekable
                  ? (value) {
                      setState(() => _scrub = null);
                      unawaited(
                        controller.seek(Duration(milliseconds: value.round())),
                      );
                    }
                  : null,
              semanticFormatterCallback: (value) =>
                  durationLabel(Duration(milliseconds: value.round())),
            ),
          ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(durationLabel(elapsed)),
              InkWell(
                onTap: () => setState(() => _remaining = !_remaining),
                borderRadius: BorderRadius.circular(8),
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Text(
                    duration <= 0
                        ? '—'
                        : _remaining
                        ? '-${durationLabel(remaining)}'
                        : durationLabel(state.duration),
                    semanticsLabel: _remaining
                        ? 'Remaining ${durationLabel(remaining)}. Tap to show duration.'
                        : 'Duration ${durationLabel(state.duration)}. Tap to show remaining time.',
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _transport(BuildContext context, AudioServices audio, bool longForm) {
    final controller = audio.controller;
    final playing = controller.playing;
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        ShuffleButton(
          on: controller.shuffle,
          onPressed: () {
            unawaited(controller.setShuffle(!controller.shuffle));
            // setShuffle updates the queue before it returns.
            _announce(controller.shuffle ? 'Shuffle on' : 'Shuffle off');
          },
        ),
        if (longForm)
          IconButton(
            tooltip: 'Back ${audio.store.skipBack.inSeconds} seconds',
            icon: const Icon(Icons.replay),
            onPressed: () => controller.seekBy(-audio.store.skipBack),
          ),
        IconButton(
          tooltip: 'Previous',
          iconSize: 32,
          icon: const Icon(Icons.skip_previous_rounded),
          onPressed: controller.hasPrevious ? controller.previous : null,
        ),
        SizedBox.square(
          dimension: 72,
          child: FilledButton(
            style: FilledButton.styleFrom(
              shape: const CircleBorder(),
              padding: EdgeInsets.zero,
            ),
            onPressed: controller.togglePlay,
            child: Icon(
              playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
              size: 40,
              semanticLabel: playing ? 'Pause' : 'Play',
            ),
          ),
        ),
        IconButton(
          tooltip: 'Next',
          iconSize: 32,
          icon: const Icon(Icons.skip_next_rounded),
          onPressed: controller.hasNext ? controller.next : null,
        ),
        if (longForm)
          IconButton(
            tooltip: 'Forward ${audio.store.skipForward.inSeconds} seconds',
            icon: const Icon(Icons.forward_30),
            onPressed: () => controller.seekBy(audio.store.skipForward),
          ),
        RepeatButton(
          mode: controller.repeat,
          onPressed: () {
            controller.cycleRepeat();
            _announce(controller.repeat.label);
          },
        ),
      ],
    );
  }

  void _announce(String text) {
    showAudioMessage(context, text);
  }

  Future<void> _enlarge(BuildContext context, AudioTrack track) =>
      showDialog<void>(
        context: context,
        builder: (dialog) => Dialog(
          insetPadding: const EdgeInsets.all(16),
          child: Stack(
            children: [
              InteractiveViewer(
                maxScale: 4,
                child: LayoutBuilder(
                  builder: (context, bounds) => AudioArtwork(
                    track: track,
                    size: math.min(bounds.maxWidth, 640),
                    radius: 16,
                  ),
                ),
              ),
              Positioned(
                top: 4,
                right: 4,
                child: IconButton.filledTonal(
                  tooltip: 'Close',
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.pop(dialog),
                ),
              ),
            ],
          ),
        ),
      );

  /// The listening tools as an even grid: one row on wide screens, two rows
  /// of three on phones, so nothing wraps unevenly.
  Widget _extras(BuildContext context, AudioServices audio, AudioTrack track) {
    final controller = audio.controller;
    final sleepAt = controller.sleepAt;
    final tools = <Widget>[
      _Tool(
        icon: Icons.lyrics_outlined,
        label: 'Lyrics',
        onPressed: () => Navigator.of(context).push<void>(
          MaterialPageRoute(builder: (_) => LyricsScreen(track: track)),
        ),
      ),
      _Tool(
        icon: Icons.equalizer,
        label: 'Equalizer',
        active: audio.store.effects.enabled,
        onPressed: () => openEqualizer(context),
      ),
      _Tool(
        icon: Icons.speed,
        label: '${_speed(controller.rate)}×',
        tooltip: 'Playback speed ${_speed(controller.rate)} times',
        active: controller.rate != 1,
        onPressed: () => showSpeedSheet(context),
      ),
      _Tool(
        icon: controller.sleepTimerActive
            ? Icons.bedtime
            : Icons.bedtime_outlined,
        labelWidget: controller.sleepAfterTrack
            ? const Text('After track', maxLines: 1)
            : sleepAt == null
            ? const Text('Sleep', maxLines: 1)
            : _Countdown(until: sleepAt),
        tooltip: controller.sleepTimerActive
            ? 'Sleep timer on. Tap to change or cancel.'
            : 'Sleep timer',
        active: controller.sleepTimerActive,
        onPressed: () => showSleepTimerSheet(context),
      ),
      _Tool(
        icon: Icons.bookmark_border,
        label: 'Bookmarks',
        onPressed: () => showBookmarksSheet(context, track),
      ),
      _Tool(
        icon: Icons.info_outline,
        label: 'Info',
        tooltip: 'Track information',
        onPressed: () => showTrackInfo(context, track),
      ),
    ];
    return LayoutBuilder(
      builder: (context, bounds) {
        if (bounds.maxWidth >= tools.length * 76) {
          return Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: tools,
          );
        }
        final half = tools.length ~/ 2;
        return Column(
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: tools.sublist(0, half),
            ),
            const SizedBox(height: 4),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: tools.sublist(half),
            ),
          ],
        );
      },
    );
  }

  Widget _moreMenu(
    BuildContext context,
    AudioServices audio,
    AudioTrack track,
  ) => PopupMenuButton<String>(
    tooltip: 'More options',
    onSelected: (value) {
      switch (value) {
        case 'info':
          showTrackInfo(context, track);
        case 'playlist':
          addToPlaylist(context, [track]);
        case 'stop':
          unawaited(audio.controller.stop());
          Navigator.maybePop(context);
      }
    },
    itemBuilder: (_) => [
      const PopupMenuItem(value: 'info', child: Text('File information')),
      if (canFavorite(track))
        const PopupMenuItem(value: 'playlist', child: Text('Add to playlist')),
      const PopupMenuItem(value: 'stop', child: Text('Stop and close player')),
    ],
  );
}

/// Shuffle with a visible On label, so the state never depends on colour.
class ShuffleButton extends StatelessWidget {
  const ShuffleButton({super.key, required this.on, required this.onPressed});

  final bool on;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return _StateButton(
      icon: Icons.shuffle,
      badge: on ? 'ON' : null,
      color: on ? colors.primary : colors.onSurfaceVariant,
      label: on ? 'Shuffle on' : 'Shuffle off',
      onPressed: onPressed,
    );
  }
}

/// Repeat off, all and one, each with its own icon or label:
/// off is a neutral icon, all shows "ALL", one shows the 1 icon and "ONE".
class RepeatButton extends StatelessWidget {
  const RepeatButton({super.key, required this.mode, required this.onPressed});

  final QueueRepeat mode;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return _StateButton(
      icon: mode == QueueRepeat.one ? Icons.repeat_one : Icons.repeat,
      badge: switch (mode) {
        QueueRepeat.off => null,
        QueueRepeat.all => 'ALL',
        QueueRepeat.one => 'ONE',
      },
      color: mode == QueueRepeat.off ? colors.onSurfaceVariant : colors.primary,
      label: '${mode.label}. Tap to change.',
      onPressed: onPressed,
    );
  }
}

class _StateButton extends StatelessWidget {
  const _StateButton({
    required this.icon,
    required this.badge,
    required this.color,
    required this.label,
    required this.onPressed,
  });

  final IconData icon;
  final String? badge;
  final Color color;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: label,
    excludeSemantics: true,
    child: Tooltip(
      message: label,
      child: InkResponse(
        onTap: onPressed,
        radius: 28,
        child: SizedBox(
          width: 52,
          height: 52,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, color: color),
              Text(
                badge ?? '',
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.5,
                  color: color,
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _Tool extends StatelessWidget {
  const _Tool({
    required this.icon,
    required this.onPressed,
    this.label,
    this.labelWidget,
    this.tooltip,
    this.active = false,
  });

  final IconData icon;
  final VoidCallback onPressed;
  final String? label;
  final Widget? labelWidget;
  final String? tooltip;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final color = active ? colors.primary : colors.onSurface;
    return Tooltip(
      message: tooltip ?? label ?? '',
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onPressed,
        child: SizedBox(
          width: 76,
          height: 60,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, color: color),
              const SizedBox(height: 4),
              DefaultTextStyle.merge(
                style: TextStyle(fontSize: 12, color: color),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                child: labelWidget ?? Text(label ?? ''),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A sleep-timer countdown that ticks once a second on its own timer, so it
/// does not depend on playback updates.
class _Countdown extends StatefulWidget {
  const _Countdown({required this.until});

  final DateTime until;

  @override
  State<_Countdown> createState() => _CountdownState();
}

class _CountdownState extends State<_Countdown> {
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      Text(durationLabel(_until(widget.until)));
}

String _speed(double rate) =>
    rate == rate.roundToDouble() ? rate.toStringAsFixed(1) : '$rate';

Duration _until(DateTime time) {
  final left = time.difference(DateTime.now());
  return left.isNegative ? Duration.zero : left;
}

// Playback speed -------------------------------------------------------------

Future<void> showSpeedSheet(BuildContext context) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  builder: (sheet) {
    final audio = AudioScope.of(sheet);
    return ListenableBuilder(
      listenable: audio.controller,
      builder: (sheet, _) {
        final controller = audio.controller;
        final rate = controller.rate;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Playback speed',
                  style: Theme.of(sheet).textTheme.titleMedium,
                ),
                const SizedBox(height: 4),
                Text(
                  '${_speed(rate)}× · Pitch is preserved.',
                  style: TextStyle(
                    color: Theme.of(sheet).colorScheme.onSurfaceVariant,
                  ),
                ),
                Slider(
                  value: rate.clamp(0.5, 3.0),
                  min: 0.5,
                  max: 3,
                  divisions: 50,
                  label: '${_speed(rate)}×',
                  onChanged: controller.setRate,
                  semanticFormatterCallback: (value) =>
                      '${value.toStringAsFixed(2)} times',
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final speed in playbackSpeeds)
                      ChoiceChip(
                        label: Text('${_speed(speed)}×'),
                        selected: (rate - speed).abs() < 0.001,
                        onSelected: (_) => controller.setRate(speed),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: () => controller.setRate(1),
                    child: const Text('Reset to normal speed'),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  },
);

// Sleep timer ----------------------------------------------------------------

Future<void> showSleepTimerSheet(BuildContext context) async {
  final controller = AudioScope.of(context).controller;
  const custom = Duration(days: 1);
  const afterTrack = Duration(days: 2);
  final choice = await showModalBottomSheet<Duration?>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheet) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(sheet).height * 0.8,
        ),
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              title: Text(
                'Sleep timer',
                style: Theme.of(sheet).textTheme.titleMedium,
              ),
              subtitle: const Text('Playback pauses when the timer ends.'),
            ),
            for (final minutes in [5, 10, 15, 30, 45, 60])
              ListTile(
                leading: const Icon(Icons.timer_outlined),
                title: Text('$minutes minutes'),
                onTap: () => Navigator.pop(sheet, Duration(minutes: minutes)),
              ),
            ListTile(
              leading: const Icon(Icons.music_off_outlined),
              title: const Text('End of current track'),
              onTap: () => Navigator.pop(sheet, afterTrack),
            ),
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: const Text('Custom duration'),
              onTap: () => Navigator.pop(sheet, custom),
            ),
            if (controller.sleepTimerActive)
              ListTile(
                leading: const Icon(Icons.close),
                title: const Text('Turn off sleep timer'),
                onTap: () => Navigator.pop(sheet, Duration.zero),
              ),
          ],
        ),
      ),
    ),
  );
  if (choice == null || !context.mounted) return;
  if (choice == Duration.zero) {
    controller.cancelSleepTimer();
  } else if (choice == afterTrack) {
    controller.sleepAfterCurrentTrack();
  } else if (choice == custom) {
    final text = await askForText(
      context,
      title: 'Custom sleep timer',
      label: 'Minutes (1 to 720)',
      action: 'Start',
      maxLength: 3,
    );
    final minutes = int.tryParse(text?.trim() ?? '');
    if (minutes == null || minutes < 1 || minutes > 720) {
      if (text != null && context.mounted) {
        showAudioMessage(context, 'Enter a number of minutes from 1 to 720.');
      }
      return;
    }
    controller.setSleepTimer(Duration(minutes: minutes));
  } else {
    controller.setSleepTimer(choice);
  }
}

// Bookmarks ------------------------------------------------------------------

Future<void> showBookmarksSheet(
  BuildContext context,
  AudioTrack track,
) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  builder: (sheet) {
    final audio = AudioScope.of(sheet);
    return ListenableBuilder(
      listenable: audio.store,
      builder: (sheet, _) {
        final marks = audio.store.bookmarks(track.reference);
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(sheet).height * 0.7,
            ),
            child: ListView(
              shrinkWrap: true,
              children: [
                ListTile(
                  title: Text(
                    'Bookmarks',
                    style: Theme.of(sheet).textTheme.titleMedium,
                  ),
                  subtitle: Text(track.title, maxLines: 1),
                ),
                if (canFavorite(track))
                  ListTile(
                    leading: const Icon(Icons.bookmark_add_outlined),
                    title: Text(
                      'Add bookmark at ${durationLabel(audio.controller.state.position)}',
                    ),
                    onTap: () => runAudioAction(
                      sheet,
                      () => audio.store.addBookmark(
                        track.reference,
                        Bookmark(audio.controller.state.position),
                      ),
                    ),
                  )
                else
                  const ListTile(
                    title: Text(
                      'Bookmarks are available for files in your library.',
                    ),
                  ),
                if (marks.isEmpty && canFavorite(track))
                  const ListTile(title: Text('No bookmarks yet.')),
                for (final (index, mark) in marks.indexed)
                  ListTile(
                    leading: const Icon(Icons.bookmark_outline),
                    title: Text(durationLabel(mark.position)),
                    subtitle: mark.label.isEmpty ? null : Text(mark.label),
                    onTap: () {
                      Navigator.pop(sheet);
                      unawaited(audio.controller.seek(mark.position));
                    },
                    trailing: IconButton(
                      tooltip: 'Remove bookmark',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () => runAudioAction(
                        sheet,
                        () =>
                            audio.store.removeBookmark(track.reference, index),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  },
);

// Track information ----------------------------------------------------------

/// Shows the facts PORTA knows about [track]. Missing values are omitted
/// rather than invented.
Future<void> showTrackInfo(BuildContext context, AudioTrack track) {
  final audio = AudioScope.of(context);
  final resolved = audio.loadedLibrary?.resolve(track) ?? track;
  final controller = audio.controller;
  final current = controller.track?.reference == track.reference;
  final state = controller.state;
  final params = state.audioParams;
  final tags = resolved.tags;
  final location = resolved.reference.scheme == 'file'
      ? resolved.reference.toFilePath()
      : null;
  final facts = <(String, String)>[
    ('Title', resolved.title),
    ('Filename', resolved.filename),
    if (tags.artist case final value?) ('Artist', value),
    if (tags.album case final value?) ('Album', value),
    if (tags.albumArtist case final value?) ('Album artist', value),
    if (tags.composer case final value?) ('Composer', value),
    if (tags.genre case final value?) ('Genre', value),
    if (tags.year case final value?) ('Year', '$value'),
    if (tags.track case final value?) ('Track number', '$value'),
    if (tags.disc case final value?) ('Disc number', '$value'),
    if (resolved.duration ?? (current ? state.duration : null) case final value?
        when value > Duration.zero)
      ('Duration', durationLabel(value)),
    if (resolved.format case final value?) ('Format', value),
    if (current)
      if (state.track.audio.codec case final codec? when codec.isNotEmpty)
        ('Codec', codec),
    if (current)
      if (state.audioBitrate case final bitrate?
          when bitrate.isFinite && bitrate > 0)
        ('Bitrate', '${(bitrate / 1000).round()} kb/s'),
    if (current)
      if (params.sampleRate case final rate?) ('Sample rate', '$rate Hz'),
    if (current)
      if (params.channelCount case final channels?)
        (
          'Channels',
          channels == 1
              ? 'Mono'
              : channels == 2
              ? 'Stereo'
              : '$channels',
        ),
    ('File size', resolved.details.sizeLabel),
    if (resolved.volume case final value?) ('Storage', value),
    if (location != null) ('Location', location),
    if (resolved.modified case final value?) ('Modified', dateLabel(value)),
  ];
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheet) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(sheet).height * 0.85,
        ),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          children: [
            Text(
              'File information',
              style: Theme.of(sheet).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            for (final (label, value) in facts)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Semantics(
                  label: '$label: $value',
                  excludeSemantics: true,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 120,
                        child: Text(
                          label,
                          style: TextStyle(
                            color: Theme.of(sheet).colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                      Expanded(child: SelectableText(value)),
                    ],
                  ),
                ),
              ),
            if (!current)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  'Codec, bitrate and sample rate appear while this track plays.',
                  style: TextStyle(
                    color: Theme.of(sheet).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              children: [
                OutlinedButton.icon(
                  icon: const Icon(Icons.copy),
                  label: const Text('Copy information'),
                  onPressed: () async {
                    await Clipboard.setData(
                      ClipboardData(
                        text: [
                          for (final (label, value) in facts) '$label: $value',
                        ].join('\n'),
                      ),
                    );
                    if (sheet.mounted) showAudioMessage(sheet, 'Copied.');
                  },
                ),
                if (canFavorite(track))
                  OutlinedButton.icon(
                    icon: const Icon(Icons.playlist_add),
                    label: const Text('Add to playlist'),
                    onPressed: () {
                      Navigator.pop(sheet);
                      addToPlaylist(context, [track]);
                    },
                  ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}

// Lyrics ---------------------------------------------------------------------

/// Picks an offline `.lrc` or text lyrics file, validates it, and persists
/// it in [AudioStore] for [track] without altering the audio file.
Future<Lyrics?> pickAndSaveOfflineLyrics(
  BuildContext context,
  AudioTrack track, {
  Future<SelectedFile?> Function() pickFile = pickSystemFile,
}) async {
  final file = await pickFile();
  if (file == null) return null;
  try {
    final bytes = await file.access.readAll(maxBytes: 512 * 1024);
    final text = utf8.decode(bytes, allowMalformed: true);
    final parsed = parseLyrics(text);
    if (!context.mounted) return null;
    if (parsed.isEmpty) {
      showAudioMessage(context, 'That file has no lyrics PORTA can read.');
      return null;
    }
    final store = AudioScope.of(context).store;
    final saved = await runAudioAction(
      context,
      () => store.setAddedLyrics(
        track.reference,
        text,
        sourceName: file.details.name,
      ),
      success: 'Added offline lyrics for ${track.title}.',
    );
    return saved ? parsed : null;
  } on FileReadException {
    if (context.mounted) {
      showAudioMessage(
        context,
        'Lyrics files must be 512 KiB or smaller and readable.',
      );
    }
    return null;
  } finally {
    await file.releaseSelection?.call();
  }
}

/// Offline lyrics from a matching `.lrc` file, embedded tags, or a lyrics file
/// the listener opens. PORTA never downloads lyrics and never changes them.
///
/// Opened for the playing track, the screen follows track changes. Results
/// of a lookup that finishes after the track changed are ignored.
class LyricsScreen extends StatefulWidget {
  const LyricsScreen({
    super.key,
    required this.track,
    this.pickFile = pickSystemFile,
  });

  final AudioTrack track;
  final Future<SelectedFile?> Function() pickFile;

  @override
  State<LyricsScreen> createState() => _LyricsScreenState();
}

class _LyricsScreenState extends State<LyricsScreen> {
  late AudioServices _audio;
  late AudioTrack _track = widget.track;
  late bool _following;
  Future<Lyrics?>? _lyrics;
  bool _follow = true;
  int _line = -1;
  Map<int, GlobalKey> _keys = {};
  final _scroll = ScrollController();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_lyrics != null) return;
    _audio = AudioScope.of(context);
    _following = _audio.controller.track == widget.track;
    _audio.controller.current.addListener(_trackChanged);
    _load(widget.track);
  }

  @override
  void dispose() {
    _audio.controller.current.removeListener(_trackChanged);
    _scroll.dispose();
    super.dispose();
  }

  void _load(AudioTrack track) {
    _track = track;
    _line = -1;
    _follow = true;
    // New keys for a new set of lines; old line widgets are discarded.
    _keys = {};
    final library = _audio.loadedLibrary;
    _lyrics = library?.lyrics(track) ?? Future.value(null);
  }

  void _trackChanged() {
    final current = _audio.controller.track;
    if (!_following || current == null || current == _track || !mounted) {
      return;
    }
    setState(() => _load(current));
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  Future<void> _openFile() async {
    final track = _track;
    final parsed = await pickAndSaveOfflineLyrics(
      context,
      track,
      pickFile: widget.pickFile,
    );
    if (!mounted || track != _track || parsed == null) return;
    setState(() {
      _keys = {};
      _line = -1;
      _lyrics = Future.value(parsed);
    });
  }

  Future<void> _removeAdded() async {
    final track = _track;
    final removed = await runAudioAction(
      context,
      () => _audio.store.clearAddedLyrics(track.reference),
      success: 'Removed added offline lyrics.',
    );
    if (!mounted || !removed || track != _track) return;
    setState(() => _load(track));
  }

  void _followLine(int line) {
    if (line == _line) return;
    _line = line;
    if (!_follow || line < 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = _keys[line]?.currentContext;
      if (target == null || !mounted) return;
      unawaited(
        Scrollable.ensureVisible(
          target,
          alignment: 0.4,
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 250),
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final audio = _audio;
    final store = audio.store;
    final colors = Theme.of(context).colorScheme;
    final scale = store.lyricsScale;
    final centered = store.lyricsCentered;
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_track.title, maxLines: 1, overflow: TextOverflow.ellipsis),
            if (_track.tags.artist case final artist?)
              Text(
                artist,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13, color: colors.onSurfaceVariant),
              ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Smaller text',
            icon: const Icon(Icons.text_decrease),
            onPressed: scale <= 0.8
                ? null
                : () => runAudioAction(
                    context,
                    () => store.setLyricsStyle(scale: scale - 0.1),
                  ),
          ),
          IconButton(
            tooltip: 'Larger text',
            icon: const Icon(Icons.text_increase),
            onPressed: scale >= 2.0
                ? null
                : () => runAudioAction(
                    context,
                    () => store.setLyricsStyle(scale: scale + 0.1),
                  ),
          ),
          PopupMenuButton<String>(
            tooltip: 'Lyrics options',
            onSelected: (value) {
              switch (value) {
                case 'align':
                  unawaited(
                    runAudioAction(
                      context,
                      () => store.setLyricsStyle(centered: !centered),
                    ),
                  );
                case 'open':
                  unawaited(_openFile());
                case 'removeAdded':
                  unawaited(_removeAdded());
                case 'earlier' || 'later' || 'reset':
                  final current = store.lyricsOffset(_track.reference);
                  final next = switch (value) {
                    'earlier' => current - const Duration(milliseconds: 500),
                    'later' => current + const Duration(milliseconds: 500),
                    _ => Duration.zero,
                  };
                  unawaited(
                    runAudioAction(
                      context,
                      () => store.setLyricsOffset(_track.reference, next),
                      success: next == Duration.zero
                          ? 'Lyrics timing reset.'
                          : 'Lyrics timing ${_offsetLabel(next)}.',
                    ),
                  );
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'align',
                child: Text(centered ? 'Align left' : 'Centre lines'),
              ),
              const PopupMenuItem(
                value: 'earlier',
                child: Text('Show lines 0.5 s earlier'),
              ),
              const PopupMenuItem(
                value: 'later',
                child: Text('Show lines 0.5 s later'),
              ),
              if (store.lyricsOffset(_track.reference) != Duration.zero)
                PopupMenuItem(
                  value: 'reset',
                  child: Text(
                    'Reset timing (${_offsetLabel(store.lyricsOffset(_track.reference))})',
                  ),
                ),
              const PopupMenuItem(
                value: 'open',
                child: Text('Open lyrics file'),
              ),
              if (store.hasAddedLyrics(_track.reference))
                const PopupMenuItem(
                  value: 'removeAdded',
                  child: Text('Remove added lyrics'),
                ),
            ],
          ),
        ],
      ),
      body: ListenableBuilder(
        listenable: store,
        builder: (context, _) => FutureBuilder<Lyrics?>(
          future: _lyrics,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            final lyrics = snapshot.data;
            if (lyrics == null) {
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text(
                        'No lyrics found for this track.\n\nPORTA reads offline lyrics added here, embedded lyrics in the file, or a .lrc file with the same name in the same folder.',
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 12),
                      OutlinedButton.icon(
                        icon: const Icon(Icons.file_open_outlined),
                        label: const Text('Add offline lyrics'),
                        onPressed: _openFile,
                      ),
                    ],
                  ),
                ),
              );
            }
            return NotificationListener<UserScrollNotification>(
              onNotification: (notification) {
                if (lyrics.synced && _follow) setState(() => _follow = false);
                return false;
              },
              child: ListenableBuilder(
                listenable: audio.controller,
                builder: (context, _) {
                  final playingThis = audio.controller.track == _track;
                  final line = playingThis
                      ? lyrics.lineAt(
                          audio.controller.state.position -
                              store.lyricsOffset(_track.reference),
                        )
                      : -1;
                  _followLine(line);
                  final base = Theme.of(context).textTheme.titleMedium!;
                  return Stack(
                    children: [
                      ListView.builder(
                        controller: _scroll,
                        padding: const EdgeInsets.fromLTRB(24, 24, 24, 96),
                        itemCount: lyrics.lines.length,
                        itemBuilder: (context, index) {
                          final entry = lyrics.lines[index];
                          final current = index == line;
                          final text = Text(
                            entry.text,
                            textAlign: centered
                                ? TextAlign.center
                                : TextAlign.start,
                            style: base.copyWith(
                              fontSize: (base.fontSize ?? 16) * scale,
                              height: 1.4,
                              fontWeight: current
                                  ? FontWeight.w700
                                  : FontWeight.w400,
                              color: !lyrics.synced || current
                                  ? colors.onSurface
                                  : colors.onSurfaceVariant,
                            ),
                          );
                          return Padding(
                            key: _keys.putIfAbsent(index, GlobalKey.new),
                            padding: EdgeInsets.symmetric(
                              vertical: entry.text.isEmpty ? 10 : 6,
                            ),
                            // Synchronized lines can be tapped to play from
                            // their real timestamp. Plain lyrics have no
                            // timestamps, so they never seek.
                            child: lyrics.synced && playingThis
                                ? InkWell(
                                    borderRadius: BorderRadius.circular(8),
                                    onTap: () {
                                      setState(() => _follow = true);
                                      unawaited(
                                        audio.controller.seek(
                                          entry.time! +
                                              store.lyricsOffset(
                                                _track.reference,
                                              ),
                                        ),
                                      );
                                    },
                                    child: SizedBox(
                                      width: double.infinity,
                                      child: text,
                                    ),
                                  )
                                : SizedBox(width: double.infinity, child: text),
                          );
                        },
                      ),
                      if (lyrics.synced && !_follow && playingThis)
                        Positioned(
                          bottom: 24,
                          left: 0,
                          right: 0,
                          child: Center(
                            child: FilledButton.tonalIcon(
                              icon: const Icon(Icons.my_location),
                              label: const Text('Return to current line'),
                              onPressed: () {
                                setState(() => _follow = true);
                                _line = -2;
                              },
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            );
          },
        ),
      ),
      bottomNavigationBar: _LyricsControls(controller: audio.controller),
    );
  }
}

/// Compact playback controls so the listener can pause without leaving
/// Lyrics.
class _LyricsControls extends StatelessWidget {
  const _LyricsControls({required this.controller});

  final AudioController controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      if (!controller.active) return const SizedBox.shrink();
      final state = controller.state;
      final total = state.duration.inMilliseconds;
      final colors = Theme.of(context).colorScheme;
      return Material(
        color: colors.surfaceContainerHigh,
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ExcludeSemantics(
                child: LinearProgressIndicator(
                  minHeight: 2,
                  value: total <= 0
                      ? 0
                      : (state.position.inMilliseconds / total).clamp(0.0, 1.0),
                ),
              ),
              Row(
                children: [
                  const SizedBox(width: 16),
                  Expanded(
                    child: Text(
                      controller.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Previous',
                    icon: const Icon(Icons.skip_previous_rounded),
                    onPressed: controller.previous,
                  ),
                  IconButton(
                    tooltip: controller.playing ? 'Pause' : 'Play',
                    iconSize: 32,
                    icon: Icon(
                      controller.playing
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded,
                      color: colors.primary,
                    ),
                    onPressed: controller.togglePlay,
                  ),
                  IconButton(
                    tooltip: 'Next',
                    icon: const Icon(Icons.skip_next_rounded),
                    onPressed: controller.hasNext ? controller.next : null,
                  ),
                  const SizedBox(width: 4),
                ],
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// "0.5 s later" or "1.5 s earlier" for a lyrics timing offset.
String _offsetLabel(Duration offset) {
  final seconds = (offset.inMilliseconds.abs() / 1000).toStringAsFixed(1);
  return offset.isNegative ? '$seconds s earlier' : '$seconds s later';
}
