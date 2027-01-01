import 'package:media_kit/media_kit.dart';

/// A libmpv player for the viewer's own files. Every player that opens one is
/// made here: it starts the engine if nothing has yet, and together with
/// [keepToLocalFiles] it never follows a link found inside a file.
Player newLocalPlayer() {
  MediaKit.ensureInitialized();
  return Player(
    configuration: const PlayerConfiguration(
      title: 'PORTA',
      protocolWhitelist: ['file', 'fd', 'pipe'],
    ),
  );
}

/// Call on a [newLocalPlayer] before it opens anything.
Future<void> keepToLocalFiles(Player player) async {
  final native = player.platform as NativePlayer;
  await native.setProperty('access-references', 'no');
  await native.setProperty('autoload-files', 'no');
  await native.setProperty('load-scripts', 'no');
  await native.setProperty('ytdl', 'no');
  await native.setProperty('sub-auto', 'no');
  await native.setProperty('audio-file-auto', 'no');
  await native.setProperty('cache-on-disk', 'no');
}

/// Loads the one file named. media_kit's `open` goes through a temporary
/// playlist, which a player kept to local files refuses to follow.
Future<void> openLocalFile(Player player, Uri reference) =>
    (player.platform as NativePlayer).command([
      'loadfile',
      reference.isScheme('file')
          ? reference.toFilePath()
          : reference.toString(),
      'replace',
    ]);
