import '../../files/file_operations.dart';
import '../domain/audio_track.dart';

/// Changes to the files behind songs. PORTA normally leaves original files
/// alone; these run only when the listener asks. Deleting is shared by every
/// kind of file: see `features/bin/`.
class TrackFiles {
  const TrackFiles._();

  /// Whether PORTA can change the file behind [track].
  static bool canChange(AudioTrack track) =>
      FileOperations.canModify(track.reference);

  /// Gives the song's file a new name. The extension stays: it is added
  /// unless the new name already ends with it. Returns the new location.
  static Future<Uri> rename(AudioTrack track, String name) {
    final trimmed = name.trim();
    final old = track.details.name;
    final dot = old.lastIndexOf('.');
    final extension = dot > 0 && dot < old.length - 1 ? old.substring(dot) : '';
    final keeps =
        extension.isEmpty ||
        trimmed.toLowerCase().endsWith(extension.toLowerCase());
    return FileOperations.rename(
      track.reference,
      keeps ? trimmed : '$trimmed$extension',
    );
  }
}
