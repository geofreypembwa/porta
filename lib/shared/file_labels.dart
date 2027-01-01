/// How PORTA writes dates and sizes, the same on every screen.
library;

/// Full month names, January first.
const monthNames = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

/// A day, such as "24 Dec 2026". The month is a word, so a date can never be
/// read as month/day in one country and day/month in another.
String dateLabel(DateTime date) =>
    '${date.day} ${monthNames[date.month - 1].substring(0, 3)} ${date.year}';

/// A day and a time, such as "24 Dec 2026, 08:05".
String dateTimeLabel(DateTime date) {
  String two(int value) => value.toString().padLeft(2, '0');
  return '${dateLabel(date)}, ${two(date.hour)}:${two(date.minute)}';
}

/// A file size, such as "512 bytes", "1.5 MB" or "19 KB". Empty when the size
/// is not known.
String sizeLabel(int? bytes) {
  if (bytes == null || bytes < 0) return '';
  if (bytes == 1) return '1 byte';
  if (bytes < 1024) return '$bytes bytes';
  const units = ['KB', 'MB', 'GB', 'TB'];
  var value = bytes / 1024;
  var unit = 0;
  // Half a unit early, so 1,048,575 bytes is "1.0 MB" and never "1024 KB".
  while (value >= 1023.5 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  // 9.96 rounds to 10, which is written without a decimal.
  return '${value >= 9.95 ? value.round() : value.toStringAsFixed(1)} '
      '${units[unit]}';
}

/// Whether [path] is [folder] or lies below it. Handles `/` and `\`, so
/// that Windows paths work like the others.
bool isInFolder(String path, String folder) {
  if (path == folder) return true;
  if (folder.endsWith('/') || folder.endsWith(r'\')) {
    return path.startsWith(folder);
  }
  return path.startsWith('$folder/') || path.startsWith('$folder\\');
}

/// What a folder is called. A storage's own root has no name of its own, only
/// a number or a code.
String folderTitle(String path) {
  final parts = path
      .split(RegExp(r'[/\\]'))
      .where((p) => p.isNotEmpty)
      .toList();
  if (parts.length == 3 && parts[0] == 'storage' && parts[1] == 'emulated') {
    return 'Phone storage';
  }
  if (parts.length == 2 && parts[0] == 'storage') return 'Memory card';
  return parts.lastOrNull ?? path;
}
