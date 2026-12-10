import 'dart:typed_data';

import '../ole/xls_parser.dart';
import 'xlsx_parser.dart';

/// يقرا أي جدول إكسل: الحديث (xlsx/xlsm) أو القديم (xls 97-2003).
XlsxWorkbook parseSpreadsheet(Uint8List bytes) {
  if (bytes.length >= 4 && bytes[0] == 0xD0 && bytes[1] == 0xCF && bytes[2] == 0x11 && bytes[3] == 0xE0) {
    return parseXls(bytes);
  }
  return parseXlsx(bytes);
}

bool isLegacyXls(Uint8List b) => b.length >= 4 && b[0] == 0xD0 && b[1] == 0xCF && b[2] == 0x11 && b[3] == 0xE0;
