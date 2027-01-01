import 'dart:convert';
import 'dart:typed_data';

import '../archives/archive_reader.dart';
import '../documents/books/book_screen.dart' show BookKind;
import '../documents/books/mobi.dart' show isPalmBook;
import '../documents/simple/compound_file.dart';
import '../documents/text_format.dart';
import '../media/clip_player.dart' show ClipKind;
import '../images/formats/detect.dart';
import '../media/media_format.dart';
import '../office/office_package.dart';
import 'file_access.dart';

enum ImageFormat {
  jpeg('JPEG'),
  png('PNG'),
  gif('GIF'),
  webp('WebP'),
  bmp('BMP'),

  /// HEIC and HEIF photos. Decoded by the system, so only where it can:
  /// Android 9 and later, iOS and macOS.
  heic('HEIC'),

  /// AVIF pictures. The system decodes these too: Android 12 and later, iOS
  /// 16 and macOS 13.
  avif('AVIF'),

  /// An icon or cursor; the engine reads its largest size.
  ico('Icon'),
  wbmp('WBMP'),

  // The rest PORTA reads itself: see `images/formats/`.
  tiff('TIFF'),
  tga('TGA'),
  pnm('Netpbm'),
  qoi('QOI'),
  pcx('PCX'),
  exr('EXR'),
  psd('Photoshop'),
  layered('Krita or OpenRaster'),
  icns('Apple icon'),
  raw('Camera RAW'),
  svg('SVG');

  const ImageFormat(this.label);
  final String label;
}

final _pdfHeader = RegExp(r'^%PDF-[0-9]\.[0-9](?:\r?$)', multiLine: true);

sealed class FileRoute {
  const FileRoute();
}

class ImageRoute extends FileRoute {
  const ImageRoute(this.format);
  final ImageFormat format;
}

class MediaRoute extends FileRoute {
  const MediaRoute(this.format);
  final MediaFormat format;
}

class TextRoute extends FileRoute {
  const TextRoute(this.format);
  final TextFormat format;
}

/// A ZIP or TAR archive, or a compressed file, whose entries are listed.
class ArchiveRoute extends FileRoute {
  const ArchiveRoute(this.kind);
  final ArchiveKind kind;
}

/// ZIP files that are documents, which wait for readers of their own rather
/// than being shown as a list of parts.
/// ZIP documents shown in a simple view: their words, or their sheets.
const FileRoute _words = TextRoute(TextFormat.wordPackage);
const FileRoute _slides = TextRoute(TextFormat.slidesPackage);
const FileRoute _openText = TextRoute(TextFormat.openText);
const FileRoute _openSlides = TextRoute(TextFormat.openSlides);
const FileRoute _sheets = SpreadsheetRoute();

const _simpleByExtension = {
  'docm': _words, 'dotx': _words, 'dotm': _words, //
  'pptm': _slides, 'ppsx': _slides, 'ppsm': _slides,
  'potx': _slides, 'potm': _slides,
  'odt': _openText, 'ott': _openText,
  'odp': _openSlides, 'otp': _openSlides,
  'ods': _sheets, 'ots': _sheets,
};

const _simpleByMime = {
  'application/vnd.oasis.opendocument.text': _openText,
  'application/vnd.oasis.opendocument.presentation': _openSlides,
  'application/vnd.oasis.opendocument.spreadsheet': _sheets,
};

/// An eBook, saved web page or XPS document, shown a part at a time.
class BookRoute extends FileRoute {
  const BookRoute(this.kind);
  final BookKind kind;
}

/// A voice recording or MIDI file, for which PORTA's own engine has no part.
class ClipRoute extends FileRoute {
  const ClipRoute(this.kind);
  final ClipKind kind;
}

class PdfRoute extends FileRoute {
  const PdfRoute();
}

class OfficeRoute extends FileRoute {
  const OfficeRoute(this.kind, {this.document});
  final OfficeKind kind;
  final OfficePackage? document;
}

/// An Excel workbook (XLSX or XLSM) or a CSV/TSV table, shown in PORTA's
/// spreadsheet grid.
class SpreadsheetRoute extends FileRoute {
  const SpreadsheetRoute({this.delimited = false});
  final bool delimited;
}

const _workbookExtensions = {'xlsx', 'xlsm'};
const _workbookMimes = {
  'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  'application/vnd.ms-excel.sheet.macroenabled.12',
};
const _delimitedExtensions = {'csv', 'tsv', 'tab'};
const _delimitedMimes = {'text/csv', 'text/tab-separated-values'};

class OfficeProblemRoute extends FileRoute {
  const OfficeProblemRoute(this.issue);
  final OfficeIssue issue;
}

enum FileIssue {
  unsupported,
  empty,
  invalidImage,
  invalidMedia,
  invalidPdf,
  inaccessible,
}

class MetadataRoute extends FileRoute {
  const MetadataRoute(this.issue);
  final FileIssue issue;
}

Future<FileRoute> routeFile(SelectedFile selection) async {
  try {
    final prefix = await selection.access.readPrefix(256);
    if (prefix.isEmpty) return const MetadataRoute(FileIssue.empty);
    final format = detectImageFormat(
      prefix,
      extension: selection.details.extension,
    );
    if (format != null) return ImageRoute(format);
    final mime = selection.details.mimeType
        ?.split(';')
        .first
        .trim()
        .toLowerCase();
    final utf16 =
        prefix.length >= 2 &&
        (prefix[0] == 0xff && prefix[1] == 0xfe ||
            prefix[0] == 0xfe && prefix[1] == 0xff);
    final delimited =
        _delimitedExtensions.contains(selection.details.extension) ||
        _delimitedMimes.contains(mime);
    final text = TextFormat.fromHints(selection.details.extension, mime);
    final opening = latin1.decode(prefix);
    if (opening.startsWith('#!AMR')) return const ClipRoute(ClipKind.amr);
    if (opening.startsWith('MThd')) return const ClipRoute(ClipKind.midi);
    // A 3GA is AMR kept in the container of a phone video.
    if (selection.details.extension == '3ga' &&
        opening.length > 8 &&
        opening.startsWith('ftyp', 4)) {
      return const ClipRoute(ClipKind.amr);
    }
    // The mark FF FE also passes for the start of an MP3 frame, so a file
    // that says it is text and opens with a text mark is read as text.
    if (!(utf16 && (delimited || text != null))) {
      final media = detectMediaFormat(
        prefix,
        extension: selection.details.extension,
      );
      if (media != null) return MediaRoute(media);
    }
    // PDF headers contain a version number. The PDF engine validates the rest.
    if (_pdfHeader.hasMatch(latin1.decode(prefix))) {
      return const PdfRoute();
    }
    if (isPalmBook(prefix)) return const BookRoute(BookKind.mobi);
    // An EPUB says what it is in the first file of its ZIP.
    final start = latin1.decode(prefix);
    if (hasOfficeZipHeader(prefix) &&
        (selection.details.extension == 'epub' ||
            mime == 'application/epub+zip' ||
            start.contains('mimetypeapplication/epub+zip'))) {
      return const BookRoute(BookKind.epub);
    }
    final extension = selection.details.extension;
    if (hasOfficeZipHeader(prefix) &&
        (extension == 'xps' || extension == 'oxps')) {
      return const BookRoute(BookKind.xps);
    }
    // A saved web page begins with the headers of a message.
    if ((extension == 'mht' || extension == 'mhtml') && start.contains(':') ||
        start.contains('Snapshot-Content-Location:')) {
      return const BookRoute(BookKind.webArchive);
    }
    if (start.contains('<FictionBook') ||
        selection.details.extension == 'fb2' && start.contains('<?xml')) {
      return const BookRoute(BookKind.fb2);
    }
    if (latin1.decode(prefix).startsWith(r'{\rtf')) {
      return const TextRoute(TextFormat.rich);
    }
    final looksLikeOffice = OfficeKind.matchesHint(
      selection.details.extension,
      mime,
    );
    // Workbooks go to PORTA's own spreadsheet reader, which checks the
    // package itself and reports what it cannot show.
    if (hasOfficeZipHeader(prefix) &&
        (_workbookExtensions.contains(selection.details.extension) ||
            _workbookMimes.contains(mime))) {
      return const SpreadsheetRoute();
    }
    if (hasOfficeZipHeader(prefix)) {
      final simple =
          _simpleByExtension[selection.details.extension] ??
          _simpleByMime[mime];
      if (simple != null) return simple;
      try {
        final package = await readOfficePackage(selection.access);
        if (package != null) {
          if (package.kind == OfficeKind.workbook) {
            return const SpreadsheetRoute();
          }
          return OfficeRoute(package.kind, document: package);
        }
      } on OfficePackageException catch (error) {
        if (error.issue == OfficeIssue.inaccessible) {
          return const MetadataRoute(FileIssue.inaccessible);
        }
        if (looksLikeOffice) return OfficeProblemRoute(error.issue);
      }
      if (looksLikeOffice) {
        return const OfficeProblemRoute(OfficeIssue.corrupt);
      }
      return const ArchiveRoute(ArchiveKind.zip);
    }
    // Word, Excel and PowerPoint before 2007, and encrypted ones after.
    if (isCompoundFile(prefix)) {
      if (looksLikeOffice) {
        return const OfficeProblemRoute(OfficeIssue.encrypted);
      }
      switch ((selection.details.extension, mime)) {
        case ('doc' || 'dot', _) || (_, 'application/msword'):
          return const TextRoute(TextFormat.word97);
        case ('xls' || 'xlt', _) || (_, 'application/vnd.ms-excel'):
          return const SpreadsheetRoute();
        case ('ppt' || 'pps' || 'pot', _) ||
            (_, 'application/vnd.ms-powerpoint'):
          return const TextRoute(TextFormat.slides97);
      }
    }
    if (looksLikeOffice) return const OfficeProblemRoute(OfficeIssue.corrupt);
    if (mime == 'application/pdf' || selection.details.extension == 'pdf') {
      return const MetadataRoute(FileIssue.invalidPdf);
    }
    final looksLikeSupportedImage =
        const {
          'image/jpeg',
          'image/png',
          'image/gif',
          'image/webp',
          'image/bmp',
          'image/x-ms-bmp',
          'image/heic',
          'image/heif',
          'image/avif',
        }.contains(mime) ||
        const {
          'jpg',
          'jpeg',
          'png',
          'gif',
          'webp',
          'bmp',
          'heic',
          'heif',
          'avif',
        }.contains(selection.details.extension) ||
        pictureExtensions.contains(selection.details.extension);
    if (looksLikeSupportedImage) {
      return const MetadataRoute(FileIssue.invalidImage);
    }
    const supportedMediaMimes = {
      'audio/wav',
      'audio/x-wav',
      'audio/flac',
      'audio/mpeg',
      'audio/ogg',
      'audio/mp4',
      'video/mp4',
      'video/webm',
      'video/x-matroska',
      'video/quicktime',
      'video/x-msvideo',
    };
    if (mediaExtensions.contains(selection.details.extension) ||
        supportedMediaMimes.contains(mime)) {
      return const MetadataRoute(FileIssue.invalidMedia);
    }
    final archive = detectArchive(prefix, selection.details.extension);
    if (archive != null) return ArchiveRoute(archive);
    if (delimited && (utf16 || !prefix.contains(0))) {
      return const SpreadsheetRoute(delimited: true);
    }
    if (text != null && (utf16 || !prefix.contains(0))) return TextRoute(text);
    return const MetadataRoute(FileIssue.unsupported);
  } on FileReadException {
    return const MetadataRoute(FileIssue.inaccessible);
  }
}

/// [extension] helps with the formats that have no mark of their own, and
/// tells a camera's RAW file from the TIFF it is built like.
ImageFormat? detectImageFormat(Uint8List bytes, {String? extension}) {
  bool matches(int offset, List<int> signature) {
    if (bytes.length < offset + signature.length) return false;
    for (var i = 0; i < signature.length; i++) {
      if (bytes[offset + i] != signature[i]) return false;
    }
    return true;
  }

  if (matches(0, const [0xff, 0xd8, 0xff])) return ImageFormat.jpeg;
  if (matches(0, const [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])) {
    return ImageFormat.png;
  }
  if (matches(0, const [0x47, 0x49, 0x46, 0x38, 0x37, 0x61]) ||
      matches(0, const [0x47, 0x49, 0x46, 0x38, 0x39, 0x61])) {
    return ImageFormat.gif;
  }
  if (matches(0, const [0x52, 0x49, 0x46, 0x46]) &&
      matches(8, const [0x57, 0x45, 0x42, 0x50]) &&
      (matches(12, const [0x56, 0x50, 0x38, 0x20]) ||
          matches(12, const [0x56, 0x50, 0x38, 0x4c]) ||
          matches(12, const [0x56, 0x50, 0x38, 0x58]))) {
    return ImageFormat.webp;
  }
  if (bytes.length >= 18 && matches(0, const [0x42, 0x4d])) {
    final header = ByteData.sublistView(bytes);
    final dataOffset = header.getUint32(10, Endian.little);
    final dibSize = header.getUint32(14, Endian.little);
    if (const {12, 40, 52, 56, 108, 124}.contains(dibSize) &&
        dataOffset >= 14 + dibSize) {
      return ImageFormat.bmp;
    }
  }
  return _stillPicture(bytes) ?? detectOtherPicture(bytes, extension);
}

/// HEIC or AVIF, told apart by the brands of an ISO media file: AVIF's are
/// coded with AV1, HEIC's with HEVC. `mif1` alone says only that there is a
/// picture inside, so it needs one of those beside it.
ImageFormat? _stillPicture(Uint8List bytes) {
  if (bytes.length < 16 ||
      ascii.decode(bytes.sublist(4, 8), allowInvalid: true) != 'ftyp') {
    return null;
  }
  ImageFormat? of(int offset) =>
      switch (latin1.decode(bytes.sublist(offset, offset + 4))) {
        'avif' || 'avis' => ImageFormat.avif,
        'heic' || 'heix' || 'heim' || 'heis' => ImageFormat.heic,
        _ => null,
      };
  if (of(8) case final major?) return major;
  if (latin1.decode(bytes.sublist(8, 12)) != 'mif1') return null;
  final end = ByteData.sublistView(bytes).getUint32(0).clamp(16, bytes.length);
  for (var offset = 16; offset + 4 <= end; offset += 4) {
    if (of(offset) case final format?) return format;
  }
  return null;
}
