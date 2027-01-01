import 'dart:typed_data';

import '../simple/compound_file.dart';
import '../simple/ods_reader.dart';
import '../simple/zip_parts.dart';
import '../simple/xls_reader.dart';
import 'sheet_model.dart';
import 'xlsx_reader.dart';

/// An XLSX, an old XLS or an OpenDocument sheet, told apart by what is inside.
Future<Workbook> openWorkbook(Uint8List bytes, {int? maxCells}) async {
  if (isCompoundFile(bytes)) {
    return XlsWorkbook.open(bytes, maxCells: maxCells ?? 200000);
  }
  if (_isOpenDocument(bytes)) {
    return OdsWorkbook.open(bytes, maxCells: maxCells ?? 200000);
  }
  return XlsxWorkbook.open(
    bytes,
    limits: maxCells == null
        ? const XlsxLimits()
        : XlsxLimits(maxCells: maxCells),
  );
}

bool _isOpenDocument(Uint8List bytes) {
  try {
    final parts = ZipParts.parse(bytes);
    return parts.has('content.xml') && !parts.has('[Content_Types].xml');
  } on SimpleViewException {
    return false; // The XLSX reader says what is wrong.
  }
}
