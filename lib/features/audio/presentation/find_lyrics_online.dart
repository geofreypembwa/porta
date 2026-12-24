import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../files/file_access.dart';
import '../../online/lyrics_finder.dart';
import '../../online/network_gateway.dart';
import '../../online/online_feature.dart';
import '../../online/online_services.dart';
import '../audio_services.dart';
import '../domain/audio_track.dart';
import '../domain/lyrics.dart';
import 'audio_common.dart';
import '../../../shared/messages.dart';

/// "Find lyrics online": looks the song up on LRCLIB by its title, artist,
/// album and length, saves what it finds in PORTA like added offline lyrics,
/// and never touches the audio file.
///
/// Nothing is sent until the listener taps this button, and the first time
/// they are asked to switch the feature on. Shows nothing where the app has no
/// online services (tests, or a build without them).
class FindLyricsOnlineButton extends StatefulWidget {
  const FindLyricsOnlineButton({super.key, required this.track, this.onFound});

  final AudioTrack track;

  /// Called with the lyrics after they were saved.
  final void Function(Lyrics lyrics)? onFound;

  @override
  State<FindLyricsOnlineButton> createState() => _FindLyricsOnlineButtonState();
}

class _FindLyricsOnlineButtonState extends State<FindLyricsOnlineButton> {
  bool _busy = false;

  Future<bool> _allowed(OnlineServices online) async {
    final store = online.store;
    if (store.allows(OnlineFeature.lyrics)) return true;
    final agreed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('lyrics-online-consent'),
        title: const Text('Look up lyrics online?'),
        content: Text(
          'PORTA will send this song’s title, artist, album and length to '
          '${OnlineFeature.lyrics.hosts.join(', ')}, a free lyrics database. '
          'It never sends a file name or anything about your device.\n\n'
          'This switches on Online features. Update checks stay off unless '
          'you turn them on in Settings, and you can turn lyrics off there '
          'at any time.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Not now'),
          ),
          FilledButton(
            key: const Key('lyrics-online-allow'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Allow and search'),
          ),
        ],
      ),
    );
    if (agreed != true) return false;
    if (!store.enabled) {
      // Only what was asked for: lyrics on, and nothing else switched on by
      // the side door.
      await store.setFeature(OnlineFeature.updates, false);
      await store.setEnabled(true);
    }
    await store.setFeature(OnlineFeature.lyrics, true);
    return true;
  }

  Future<void> _find() async {
    final online = OnlineScope.read(context);
    if (online == null || _busy) return;
    final audio = AudioScope.of(context);
    final track = audio.loadedLibrary?.resolve(widget.track) ?? widget.track;
    final title = track.tags.title;
    final artist = track.tags.artist;
    if (!LyricsFinder.canLookUp(title, artist)) {
      showMessage(
        context,
        'PORTA looks songs up by title and artist, and this one has no '
        'title or artist in its details. Edit the track details first.',
      );
      return;
    }
    if (!await _allowed(online) || !mounted) return;
    setState(() => _busy = true);
    try {
      final found = await online.lyrics.find(
        title: title!,
        artist: artist!,
        album: track.tags.album,
        length: track.duration,
      );
      if (!mounted) return;
      final parsed = found == null ? null : parseLyrics(found.text);
      if (found == null || parsed == null || parsed.isEmpty) {
        showMessage(context, 'No lyrics found for this song online.');
        return;
      }
      final saved = await runAudioAction(
        context,
        () => audio.store.setAddedLyrics(
          widget.track.reference,
          found.text,
          sourceName: 'LRCLIB',
        ),
        success:
            'Added ${found.synced ? 'synced' : 'plain'} lyrics for '
            '${track.title}.',
      );
      if (saved && mounted) widget.onFound?.call(parsed);
    } on OnlineFailure catch (failure) {
      if (mounted) showMessage(context, failure.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Nothing about a file from Haven leaves the device.
    if (OnlineScope.read(context) == null ||
        widget.track.reference.scheme == SelectedFile.privateScheme) {
      return const SizedBox.shrink();
    }
    return FilledButton.tonalIcon(
      key: const Key('find-lyrics-online'),
      icon: _busy
          ? const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.travel_explore_outlined),
      label: const Text('Find lyrics online'),
      onPressed: _busy ? null : () => unawaited(_find()),
    );
  }
}
