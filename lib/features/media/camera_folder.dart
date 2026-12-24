final _screens = RegExp(r'screen[ _-]?(shot|record|capture)');

/// Whether [folder] holds what the phone's camera made: anything in `DCIM`,
/// on any storage volume, except screenshots and screen recordings.
bool isCameraFolder(String folder) {
  final parts = folder.toLowerCase().split(RegExp(r'[/\\]'));
  return parts.contains('dcim') && !parts.any(_screens.hasMatch);
}
