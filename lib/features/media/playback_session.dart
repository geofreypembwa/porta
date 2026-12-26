import 'dart:async';
import 'dart:io';

import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';

import '../files/file_access.dart';
import 'local_subtitles.dart';

enum PlaybackStatus { loading, ready, ended, failed }

/// The part of a playback session that the audio controller depends on.
/// [PlaybackSession] implements it with libmpv; tests can supply a fake.
abstract interface class TrackPlayer implements Listenable {
  PlaybackStatus get status;
  String? get error;
  String? get title;
  String? get artist;
  PlayerState get state;
  Future<void> open();
  Future<void> play();
  Future<void> pause();
  Future<void> togglePlay();
  Future<void> seek(Duration position);
  Future<void> setRate(double value);
  Future<void> setVolume(double value);

  /// Reads an engine property, or null when it is unavailable.
  Future<String?> property(String name);

  /// Sets an engine property, such as the audio filter chain `af`.
  Future<void> setProperty(String name, String value);
  void setForeground(bool foreground);
  void dispose();

  /// Completes after the native player and its leases finish closing.
  Future<void> get closed;
}

/// Owns one native player, its stream subscriptions and the selected file lease.
class PlaybackSession extends ChangeNotifier implements TrackPlayer {
  PlaybackSession(
    this.file, {
    this.video = false,
    this.backgroundAudio = false,
    this.initialProperties,
    this.shareAudioFocus,
  });

  final SelectedFile file;
  final bool video;
  final bool backgroundAudio;
  final Map<String, String> Function()? initialProperties;

  /// Asked each time playback starts. When true, this session plays without
  /// taking audio focus, so other apps keep playing.
  final bool Function()? shareAudioFocus;
  bool _resumeAfterInterruption = false;
  final _subscriptions = <StreamSubscription<dynamic>>[];
  Player? _player;
  MediaLease? _lease;
  AudioSession? _audioSession;
  Timer? _loadTimer;
  Duration _finishedDuration = Duration.zero;
  Directory? _subtitleDirectory;
  Directory? _secondDirectory;
  Future<void> _operations = Future.value();
  bool _closed = false;
  bool _foreground = true;
  bool _hasFocus = false;
  static int _activeFocusCount = 0;

  @override
  PlaybackStatus status = PlaybackStatus.loading;
  @override
  String? error;
  @override
  String? title;
  @override
  String? artist;
  @override
  PlayerState get state {
    final current = _player?.state ?? const PlayerState();
    return status == PlaybackStatus.ended
        ? current.copyWith(
            position: _finishedDuration,
            duration: _finishedDuration,
          )
        : current;
  }

  @override
  Future<void> open({Future<void> Function(Player)? prepare}) =>
      _queue(() async {
        try {
          MediaKit.ensureInitialized();
          final player = _player = Player(
            configuration: const PlayerConfiguration(
              title: 'Porta',
              protocolWhitelist: ['file', 'fd', 'pipe'],
            ),
          );
          final native = player.platform as NativePlayer;
          await native.setProperty('access-references', 'no');
          await native.setProperty('autoload-files', 'no');
          await native.setProperty('load-scripts', 'no');
          await native.setProperty('ytdl', 'no');
          await native.setProperty('sub-auto', 'no');
          await native.setProperty('audio-file-auto', 'no');
          await native.setProperty('cache-on-disk', 'no');
          final initial = initialProperties?.call();
          if (initial != null) {
            for (final MapEntry(:key, :value) in initial.entries) {
              try {
                await native.setProperty(key, value);
              } on Object {
                // Unsupported engine options are ignored cleanly.
              }
            }
          }
          if (video && prepare == null) await native.setProperty('vid', 'auto');
          await prepare?.call(player);
          if (_closed) return;
          await _configureAudioFocus();
          _observe(player);
          await _load();
        } on FileReadException {
          await _fail('Porta could not read this file. Choose it again.');
        } on Object {
          await _fail(
            Platform.isLinux
                ? 'The playback engine could not start. Check that libmpv is available.'
                : 'The playback engine could not start.',
          );
        }
      });

  Future<void> _configureAudioFocus() async {
    if (!Platform.isAndroid && !Platform.isIOS) return;
    final session = _audioSession = await AudioSession.instance;
    await session.configure(const AudioSessionConfiguration.music());
    _subscriptions.addAll([
      session.interruptionEventStream.listen((event) {
        unawaited(
          _queue(() async {
            if (event.begin) {
              _resumeAfterInterruption =
                  backgroundAudio &&
                  state.playing &&
                  event.type != AudioInterruptionType.unknown;
              if (state.playing) await _player?.pause();
            } else if (_resumeAfterInterruption &&
                event.type != AudioInterruptionType.unknown) {
              _resumeAfterInterruption = false;
              await _play();
            }
          }),
        );
      }),
      session.becomingNoisyEventStream.listen((_) => unawaited(pause())),
    ]);
  }

  void _observe(Player player) {
    _subscriptions.addAll([
      player.stream.playing.listen((_) => _refresh()),
      player.stream.position.listen((_) => _refresh()),
      player.stream.duration.listen((_) => _refresh()),
      player.stream.buffering.listen((_) => _refresh()),
      player.stream.rate.listen((_) => _refresh()),
      player.stream.volume.listen((_) => _refresh()),
      player.stream.audioParams.listen((_) => _refresh()),
      if (video) ...[
        player.stream.width.listen((_) => _refresh()),
        player.stream.height.listen((_) => _refresh()),
        player.stream.track.listen((_) => _refresh()),
      ],
      player.stream.tracks.listen((_) {
        if (status == PlaybackStatus.loading && _hasPlayableTrack) {
          _loadTimer?.cancel();
          status = PlaybackStatus.ready;
          unawaited(_queue(_readTags));
        }
        _refresh();
      }),
      player.stream.completed.listen((completed) {
        if (completed && status == PlaybackStatus.ready) {
          unawaited(
            _queue(() async {
              if (status != PlaybackStatus.ready) return;
              _finishedDuration = state.duration;
              status = PlaybackStatus.ended;
              await _stopAndRelease();
              _refresh();
            }),
          );
        }
      }),
      player.stream.error.listen((_) {
        if (status == PlaybackStatus.loading || _videoDecoderFailed) {
          unawaited(_queue(_decodeFailed));
        }
      }),
    ]);
  }

  bool get _hasPlayableTrack => video
      ? state.tracks.video.any(
          (track) =>
              track.id != 'auto' && track.id != 'no' && track.albumart != true,
        )
      : state.tracks.audio.any(
          (track) => track.id != 'auto' && track.id != 'no',
        );

  Future<void> _readTags() async {
    final native = _player?.platform as NativePlayer?;
    if (native == null || status != PlaybackStatus.ready) return;
    title = await native.getProperty('metadata/by-key/title');
    artist = await native.getProperty('metadata/by-key/artist');
    _refresh();
  }

  Future<void> _load() async {
    status = PlaybackStatus.loading;
    _refresh();
    _lease = await file.openMedia();
    if (_closed) return;
    _loadTimer = Timer(
      const Duration(seconds: 15),
      () => unawaited(_queue(_decodeFailed)),
    );
    final player = _player!;
    final native = player.platform as NativePlayer;
    final uri = Uri.parse(_lease!.uri);
    // media_kit's convenience open on desktop builds a temporary playlist.
    // Load the single selected file explicitly while references are disabled.
    await player.pause();
    await native.command([
      'loadfile',
      uri.isScheme('file') ? uri.toFilePath() : _lease!.uri,
      'replace',
    ]);
  }

  bool get _videoDecoderFailed =>
      video && status == PlaybackStatus.ready && state.width == null;

  Future<void> _decodeFailed() async {
    if (status == PlaybackStatus.loading || _videoDecoderFailed) {
      await _fail(
        'Porta could not decode this file. It may be damaged or use an unsupported codec.',
      );
    }
  }

  @override
  Future<void> togglePlay() => _queue(() async {
    if (state.playing) {
      _resumeAfterInterruption = false;
      await _pause();
    } else {
      await _play();
    }
  });

  @override
  Future<void> play() => _queue(_play);

  Future<void> _play() async {
    if (!_foreground || state.playing) return;
    if (status == PlaybackStatus.ended) {
      await _load();
    } else if (status != PlaybackStatus.ready) {
      return;
    }
    final session = _audioSession;
    if (session != null && !_hasFocus && shareAudioFocus?.call() != true) {
      final acquired = _activeFocusCount > 0 || await session.setActive(true);
      _hasFocus = acquired;
      if (acquired) _activeFocusCount++;
      if (!_hasFocus) {
        error = 'Audio is in use by another app. Try again.';
        _refresh();
        return;
      }
    }
    if (!_foreground || _closed) {
      await _releaseFocus();
      return;
    }
    error = null;
    await _player?.play();
    _refresh();
  }

  @override
  Future<void> pause() => _queue(() async {
    _resumeAfterInterruption = false;
    await _pause();
  });

  Future<void> stop() => _queue(() async {
    _resumeAfterInterruption = false;
    _finishedDuration = state.duration;
    status = PlaybackStatus.ended;
    await _stopAndRelease();
    _refresh();
  });

  Future<void> _pause() async {
    if (state.playing) await _player?.pause();
    await _releaseFocus();
  }

  @override
  void setForeground(bool foreground) {
    if (backgroundAudio) return;
    _foreground = foreground;
    if (!foreground) unawaited(pause());
  }

  @override
  Future<void> seek(Duration position) => _queue(() async {
    if (status != PlaybackStatus.ready || state.duration <= Duration.zero) {
      return;
    }
    final target = position < Duration.zero ? Duration.zero : position;
    await _player?.seek(target > state.duration ? state.duration : target);
  });

  @override
  Future<void> setVolume(double value) => _queue(() async {
    await _player?.setVolume(value);
  });

  @override
  Future<void> setRate(double value) => _queue(() async {
    await _player?.setRate(value);
  });

  /// Reads a libmpv property such as `hwdec-current` or `chapter-list/count`.
  /// Returns null when the player is closed or the property is unavailable.
  @override
  Future<String?> property(String name) async {
    final native = _player?.platform;
    if (native is! NativePlayer || _closed) return null;
    try {
      final value = await native.getProperty(name);
      return value.isEmpty ? null : value;
    } on Object {
      return null;
    }
  }

  /// Sets a libmpv property while the media is loaded, such as `sub-delay`.
  @override
  Future<void> setProperty(String name, String value) => _queue(() async {
    final native = _player?.platform;
    if (native is NativePlayer && status == PlaybackStatus.ready) {
      await native.setProperty(name, value);
    }
  });

  /// Runs a libmpv command such as `frame-step`.
  Future<void> command(List<String> arguments) => _queue(() async {
    final native = _player?.platform;
    if (native is NativePlayer && status == PlaybackStatus.ready) {
      await native.command(arguments);
    }
  });

  /// The current decoded video frame as PNG, without subtitles or controls.
  Future<Uint8List?> captureFrame() async {
    if (status != PlaybackStatus.ready || _closed) return null;
    try {
      return await _player?.screenshot(format: 'image/png');
    } on Object {
      return null;
    }
  }

  Future<void> selectAudioTrack(AudioTrack track) => _queue(() async {
    if (status == PlaybackStatus.ready) await _player?.setAudioTrack(track);
  });

  Future<void> selectSubtitleTrack(SubtitleTrack track) => _queue(() async {
    if (status == PlaybackStatus.ready) await _player?.setSubtitleTrack(track);
  });

  /// With [second], the file is shown as well as the main subtitles.
  Future<void> loadExternalSubtitle(
    SelectedFile selection, {
    bool second = false,
  }) => _queue(() async {
    if (status != PlaybackStatus.ready) return;
    Directory? pending;
    try {
      final text = await readLocalSubtitle(selection);
      // ASS and SSA come back as SRT.
      final extension = selection.details.extension == 'vtt' ? 'vtt' : 'srt';
      if (_closed) return;
      pending = await Directory.systemTemp.createTemp('porta-subtitle-');
      final file = await File('${pending.path}/subtitle.$extension')
          .writeAsString(text);
      final title = selection.details.name;
      if (second) {
        await _addSecondSubtitle(file.path, title);
      } else {
        await _player?.setSubtitleTrack(
          SubtitleTrack.uri(file.uri.toString(), title: title),
        );
      }
      final previous = second ? _secondDirectory : _subtitleDirectory;
      if (second) {
        _secondDirectory = pending;
      } else {
        _subtitleDirectory = pending;
      }
      pending = null;
      await _deleteSubtitleDirectory(previous);
      error = null;
    } on FileReadException catch (failure) {
      error = failure.failure == FileReadFailure.tooLarge
          ? 'Subtitle files must be 1 MB or smaller.'
          : 'Porta could not read the subtitle file.';
    } on FormatException {
      error = 'Choose a valid SRT, WebVTT, ASS or SSA subtitle file.';
    } on Exception {
      error = 'Porta could not load this subtitle file.';
    } finally {
      await _deleteSubtitleDirectory(pending);
      _refresh();
    }
  });

  /// Adds [path] beside the main subtitles without taking their place.
  Future<void> _addSecondSubtitle(String path, String title) async {
    final native = _player?.platform;
    if (native is! NativePlayer) return;
    await native.command(['sub-add', path, 'auto', title]);
    final count = int.tryParse(await native.getProperty('track-list/count'));
    for (var i = (count ?? 0) - 1; i >= 0; i--) {
      if (await native.getProperty('track-list/$i/external-filename') == path) {
        await native.setProperty(
          'secondary-sid',
          await native.getProperty('track-list/$i/id'),
        );
        return;
      }
    }
    throw const FormatException('The engine did not take the file');
  }

  Future<void> _deleteSubtitleDirectory(Directory? directory) async {
    try {
      await directory?.delete(recursive: true);
    } on FileSystemException {
      // The temporary directory may already have been cleared by the host.
    }
  }

  Future<void> _releaseFocus() async {
    if (_hasFocus) {
      _hasFocus = false;
      if (_activeFocusCount > 0) _activeFocusCount--;
      if (_activeFocusCount == 0) {
        await _audioSession?.setActive(false);
      }
    }
  }

  Future<void> _stopAndRelease() async {
    _loadTimer?.cancel();
    try {
      await _player?.stop();
    } finally {
      final subtitles = _subtitleDirectory;
      final second = _secondDirectory;
      _subtitleDirectory = null;
      _secondDirectory = null;
      await _deleteSubtitleDirectory(subtitles);
      await _deleteSubtitleDirectory(second);
      try {
        final lease = _lease;
        _lease = null;
        await lease?.release?.call();
      } finally {
        await _releaseFocus();
      }
    }
  }

  Future<void> _fail(String message) async {
    status = PlaybackStatus.failed;
    error = message;
    _refresh();
    await _stopAndRelease();
  }

  void _refresh() {
    if (!_closed) notifyListeners();
  }

  Future<void> _queue(Future<void> Function() operation) {
    return _operations = _operations
        .then((_) async {
          if (!_closed) await operation();
        })
        .catchError((Object _) {
          if (_closed) return;
          error ??= 'Porta could not complete this playback action.';
          _refresh();
        });
  }

  /// Completes after the native player and its leases finish closing.
  @override
  Future<void> get closed => _operations;

  @override
  void dispose() {
    _closed = true;
    _foreground = false;
    _loadTimer?.cancel();
    _operations = _operations
        .then((_) async {
          try {
            try {
              await Future.wait(
                _subscriptions.map((subscription) => subscription.cancel()),
              );
            } finally {
              await _stopAndRelease();
            }
          } finally {
            await _player?.dispose();
          }
        })
        .catchError((Object _) {});
    super.dispose();
  }
}
