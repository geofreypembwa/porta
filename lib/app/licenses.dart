import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Notices for what PORTA carries besides Dart packages, which Flutter lists
/// by itself: fonts and the native media and PDF libraries.
const bundledNotices = [
  ('Inter', 'assets/fonts/Inter-OFL.txt'),
  ('Plus Jakarta Sans', 'assets/fonts/PlusJakartaSans-OFL.txt'),
  (
    'Office fonts (Liberation, Carlito, Caladea)',
    'assets/licenses/office-fonts.txt',
  ),
  ('libmpv, FFmpeg and what is built into them', 'assets/licenses/libmpv.txt'),
  ('PDFium and what is built into it', 'assets/licenses/pdfium.txt'),
  ('ANGLE and what comes with it (Windows)', 'assets/licenses/angle.txt'),
];

/// Puts [bundledNotices] on the open-source licences page. Each file is read
/// only when the page is opened.
void registerBundledNotices() {
  LicenseRegistry.addLicense(() async* {
    for (final (name, asset) in bundledNotices) {
      yield LicenseEntryWithLineBreaks([
        name,
      ], await rootBundle.loadString(asset));
    }
  });
}
