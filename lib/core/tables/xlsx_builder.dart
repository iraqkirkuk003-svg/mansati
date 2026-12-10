import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import '../output_style.dart';

import '../ooxml/xlsx_parser.dart' show colName;

String _esc(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    // محارف تحكم ممنوعة بـ XML
    .replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F]'), '');

/// هل القيمة تنكتب كرقم؟ (الأرقام الطويلة مثل الإحصائي والأرقام الي تبدي بصفر تبقى نص حتى ما تتغير)
bool _asNumber(String v) {
  final t = v.trim();
  if (t.isEmpty || t != v) return false;
  if (!RegExp(r'^-?\d+(\.\d+)?$').hasMatch(t)) return false;
  final digits = t.replaceAll(RegExp(r'[-.]'), '');
  if (digits.length > 11) return false;
  if (t.length > 1 && t.startsWith('0') && !t.startsWith('0.')) return false;
  return true;
}

/// يبني ملف xlsx جديد من جداول (ورقة لكل جدول)، الصف الأول عريض، والورقة من اليمين لليسار.
Uint8List buildXlsx(
  List<(String, List<List<String>>)> sheets, {
  bool rtl = true,
  Map<int, Set<int>> highlights = const {},
  bool boldHeader = true,
}) {
  final a = Archive();
  void add(String name, String content) =>
      a.add(ArchiveFile.bytes(name, utf8.encode(content)));

  final names = <String>[];
  for (var i = 0; i < sheets.length; i++) {
    var n = sheets[i].$1.replaceAll(RegExp(r'[\\/?*\[\]:]'), ' ').trim();
    if (n.isEmpty) n = 'ورقة ${i + 1}';
    if (n.length > 31) n = n.substring(0, 31);
    var unique = n;
    var k = 2;
    while (names.contains(unique)) {
      unique = '${n.length > 28 ? n.substring(0, 28) : n} $k';
      k++;
    }
    names.add(unique);
  }

  add('[Content_Types].xml', '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>${[
    for (var i = 0; i < sheets.length; i++)
      '<Override PartName="/xl/worksheets/sheet${i + 1}.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>'
  ].join()}</Types>''');
  add('_rels/.rels', '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>''');
  add('xl/workbook.xml', '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets>${[
    for (var i = 0; i < sheets.length; i++)
      '<sheet name="${_esc(names[i])}" sheetId="${i + 1}" r:id="rId${i + 1}"/>'
  ].join()}</sheets></workbook>''');
  add('xl/_rels/workbook.xml.rels', '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">${[
    for (var i = 0; i < sheets.length; i++)
      '<Relationship Id="rId${i + 1}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet${i + 1}.xml"/>'
  ].join()}<Relationship Id="rId${sheets.length + 1}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/></Relationships>''');
  // تنسيق 0 عادي، 1 عريض، 2 مظلل أصفر
  add('xl/styles.xml', '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><fonts count="2"><font><sz val="11"/><name val="Arial"/></font><font><b/><sz val="11"/><name val="Arial"/></font></fonts><fills count="3"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill><fill><patternFill patternType="solid"><fgColor rgb="FFFFFF00"/><bgColor indexed="64"/></patternFill></fill></fills><borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders><cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs><cellXfs count="3"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/><xf numFmtId="0" fontId="1" fillId="0" borderId="0" xfId="0" applyFont="1"/><xf numFmtId="0" fontId="0" fillId="2" borderId="0" xfId="0" applyFill="1"/></cellXfs><cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles></styleSheet>''');

  for (var i = 0; i < sheets.length; i++) {
    final rows = sheets[i].$2;
    final sb = StringBuffer(
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetViews><sheetView workbookViewId="0"${rtl ? ' rightToLeft="1"' : ''}/></sheetViews><sheetData>');
    for (var r = 0; r < rows.length; r++) {
      sb.write('<row r="${r + 1}">');
      for (var c = 0; c < rows[r].length; c++) {
        final v = outDigits(rows[r][c]);
        if (v.isEmpty) continue;
        final ref = '${colName(c)}${r + 1}';
        final style = (highlights[i]?.contains(r * 100000 + c) ?? false)
            ? ' s="2"'
            : (r == 0 && boldHeader ? ' s="1"' : '');
        if (_asNumber(v)) {
          sb.write('<c r="$ref"$style><v>$v</v></c>');
        } else {
          sb.write('<c r="$ref" t="inlineStr"$style><is><t xml:space="preserve">${_esc(v)}</t></is></c>');
        }
      }
      sb.write('</row>');
    }
    sb.write('</sheetData></worksheet>');
    add('xl/worksheets/sheet${i + 1}.xml', sb.toString());
  }
  return ZipEncoder().encodeBytes(a);
}
