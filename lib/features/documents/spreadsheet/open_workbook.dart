import 'dart:typed_data';

import '../legacy/compound_file.dart';
import '../legacy/xls_reader.dart';
import 'sheet_model.dart';
import 'xlsx_reader.dart';

/// An XLSX, or an old XLS, told apart by how it begins.
Future<Workbook> openWorkbook(Uint8List bytes, {int? maxCells}) async {
  if (isCompoundFile(bytes)) {
    return XlsWorkbook.open(bytes, maxCells: maxCells ?? 200000);
  }
  return XlsxWorkbook.open(
    bytes,
    limits: maxCells == null
        ? const XlsxLimits()
        : XlsxLimits(maxCells: maxCells),
  );
}
