import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../files/file_access.dart';
import '../../online/online_feature.dart';
import '../../online/online_services.dart';
import '../audio_services.dart';
import '../domain/audio_track.dart';
import '../domain/lyrics.dart';
import 'lyrics_search_screen.dart';

/// Makes sure the listener allows lyrics lookup, asking the first time.
/// [what] says in plain words what is sent.
Future<bool> allowLyricsLookup(
  BuildContext context,
  OnlineServices online, {
  required String what,
}) async {
  final store = online.store;
  if (store.allows(OnlineFeature.lyrics)) return true;
  final agreed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      key: const Key('lyrics-online-consent'),
      scrollable: true,
      title: const Text('Look up lyrics online?'),
      content: Text(
        'PORTA will send $what to '
        '${OnlineFeature.lyrics.hosts.join(', ')}, a free lyrics database. '
        'It never sends a file or folder path or anything about your '
        'device. For a song without tags, words from its file name are '
        'filled in for you to check before searching.\n\n'
        '${store.enabled ? 'This switches on lyrics lookup.' : 'This switches on Online features, for lyrics only.'} '
        'You can turn it off in Settings at any time.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Not now'),
        ),
        FilledButton(
          key: const Key('lyrics-online-allow'),
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Allow'),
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

/// "Find lyrics online": opens a search on LRCLIB, where the listener picks
/// what to keep. The audio file is never touched.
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
  bool _opening = false;

  Future<void> _find() async {
    final online = OnlineScope.read(context);
    if (online == null || _opening) return;
    _opening = true;
    try {
      final audio = AudioScope.of(context);
      final track = audio.loadedLibrary?.resolve(widget.track) ?? widget.track;
      if (!await allowLyricsLookup(
            context,
            online,
            what: 'the title and artist shown on the next screen',
          ) ||
          !mounted) {
        return;
      }
      final saved = await openLyricsSearch(context, track);
      if (saved != null && mounted) widget.onFound?.call(saved);
    } finally {
      _opening = false;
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
      icon: const Icon(Icons.travel_explore_outlined),
      label: const Text('Find lyrics online'),
      onPressed: () => unawaited(_find()),
    );
  }
}
