final _screens = RegExp(r'screen[ _-]?(shot|record|capture)');

/// Whether [folder] holds what the phone's camera made: anything in `DCIM`,
/// on any storage volume, except screenshots and screen recordings.
bool isCameraFolder(String folder) {
  final parts = folder.toLowerCase().split(RegExp(r'[/\\]'));
  return parts.contains('dcim') && !parts.any(_screens.hasMatch);
}

/// Whether a file called [name] in [folder] is a screenshot or a recording of
/// the screen.
bool isScreenCapture(String name, String folder) =>
    _screens.hasMatch(name.toLowerCase()) ||
    folder.toLowerCase().split(RegExp(r'[/\\]')).any(_screens.hasMatch);

final _screenshots = RegExp(r'screen[ _-]?shot');

/// Whether a picture called [name] in [folder] is a screenshot. Phones say so
/// in the folder, the name or both.
bool isScreenshot(String name, String? folder) =>
    _screenshots.hasMatch(name.toLowerCase()) ||
    folder != null &&
        folder.toLowerCase().split(RegExp(r'[/\\]')).any(_screenshots.hasMatch);
