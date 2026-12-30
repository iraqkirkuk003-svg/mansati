import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'excel_ops.dart' show refreshCachedValues;
import 'formula_refs.dart';
import 'xlsx_pkg.dart';

/// بناء ملف إكسل جديد منسّق: عناوين عريضة بخلفية، حدود، عرض أعمدة، تثبيت العناوين، وزر تصفية،
/// والأرقام تُكتب أرقاماً (والطويلة مثل الإحصائي والتي تبدأ بصفر تبقى نصاً)، والمعادلات «=...» معادلات.
class XBuildSheet {
  XBuildSheet(this.name, this.rows, {this.header = true, this.rtl = true, this.highlights = const {}, this.boldRows = const {}});
  final String name;
  final List<List<String>> rows;
  final bool header, rtl;

  /// خلايا مظللة: الصف × 100000 + العمود.
  final Set<int> highlights;
  final Set<int> boldRows;
}

String _esc(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F]'), '');

bool isNumberText(String v) {
  final t = v.trim();
  if (t.isEmpty || t != v) return false;
  if (!RegExp(r'^-?\d+(\.\d+)?$').hasMatch(t)) return false;
  if (t.replaceAll(RegExp(r'[-.]'), '').length > 11) return false;
  if (t.length > 1 && t.startsWith('0') && !t.startsWith('0.')) return false;
  return true;
}

String _western(String s) => s.replaceAllMapped(RegExp('[٠-٩]'), (m) => '${m[0]!.codeUnitAt(0) - 0x660}');

Uint8List buildStyledXlsx(List<XBuildSheet> sheets) {
  final raw = _buildRaw(sheets);
  // المعادلات تُحفظ مع قيمها المحسوبة، حتى تظهر في أي عارض لا يحسب
  if (!sheets.any((s) => s.rows.any((r) => r.any((v) => v.trim().startsWith('=') && v.trim().length > 1)))) return raw;
  final pkg = XlsxPkg(raw);
  for (var i = 0; i < pkg.sheets.length; i++) {
    final s = pkg.sheet(i);
    if (refreshCachedValues(s) > 0) s.write();
  }
  return pkg.save();
}

Uint8List _buildRaw(List<XBuildSheet> sheets) {
  if (sheets.isEmpty) throw const FormatException('لا توجد أوراق');
  final a = Archive();
  void add(String n, String c) => a.add(ArchiveFile.bytes(n, utf8.encode(c)));
  final names = <String>[];
  for (var i = 0; i < sheets.length; i++) {
    var n = sheets[i].name.replaceAll(RegExp(r'[\\/?*\[\]:]'), ' ').trim();
    if (n.isEmpty) n = 'ورقة ${i + 1}';
    if (n.length > 31) n = n.substring(0, 31);
    var u = n;
    for (var k = 2; names.any((x) => x.toLowerCase() == u.toLowerCase()); k++) {
      u = '${n.length > 28 ? n.substring(0, 28) : n} $k';
    }
    names.add(u);
  }
  add('[Content_Types].xml', '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
      '<Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
      '<Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>'
      '${[for (var i = 0; i < sheets.length; i++) '<Override PartName="/xl/worksheets/sheet${i + 1}.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>'].join()}</Types>');
  add('_rels/.rels', '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>');
  add('xl/workbook.xml', '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets>'
      '${[for (var i = 0; i < sheets.length; i++) '<sheet name="${_esc(names[i])}" sheetId="${i + 1}" r:id="rId${i + 1}"/>'].join()}</sheets><calcPr fullCalcOnLoad="1"/></workbook>');
  add('xl/_rels/workbook.xml.rels', '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '${[for (var i = 0; i < sheets.length; i++) '<Relationship Id="rId${i + 1}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet${i + 1}.xml"/>'].join()}'
      '<Relationship Id="rId${sheets.length + 1}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/></Relationships>');
  const border = '<border><left style="thin"><color rgb="FFA0A0A0"/></left><right style="thin"><color rgb="FFA0A0A0"/></right><top style="thin"><color rgb="FFA0A0A0"/></top><bottom style="thin"><color rgb="FFA0A0A0"/></bottom><diagonal/></border>';
  // 0 عادي، 1 عنوان، 2 بحدود، 3 عريض بحدود، 4 مظلل بحدود
  add('xl/styles.xml', '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
      '<fonts count="2"><font><sz val="11"/><name val="Arial"/></font><font><b/><sz val="11"/><name val="Arial"/></font></fonts>'
      '<fills count="4"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill>'
      '<fill><patternFill patternType="solid"><fgColor rgb="FFD9E2F3"/><bgColor indexed="64"/></patternFill></fill>'
      '<fill><patternFill patternType="solid"><fgColor rgb="FFFFFF00"/><bgColor indexed="64"/></patternFill></fill></fills>'
      '<borders count="2"><border><left/><right/><top/><bottom/><diagonal/></border>$border</borders>'
      '<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>'
      '<cellXfs count="5"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>'
      '<xf numFmtId="0" fontId="1" fillId="2" borderId="1" xfId="0" applyFont="1" applyFill="1" applyBorder="1" applyAlignment="1"><alignment horizontal="center" vertical="center" wrapText="1"/></xf>'
      '<xf numFmtId="0" fontId="0" fillId="0" borderId="1" xfId="0" applyBorder="1"/>'
      '<xf numFmtId="0" fontId="1" fillId="0" borderId="1" xfId="0" applyFont="1" applyBorder="1"/>'
      '<xf numFmtId="0" fontId="0" fillId="3" borderId="1" xfId="0" applyFill="1" applyBorder="1"/></cellXfs>'
      '<cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles></styleSheet>');
  for (var i = 0; i < sheets.length; i++) {
    final sh = sheets[i];
    final rows = sh.rows;
    final cols = rows.fold<int>(0, (m, r) => r.length > m ? r.length : m);
    final sb = StringBuffer('<?xml version="1.0" encoding="UTF-8" standalone="yes"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">');
    sb.write('<dimension ref="${rows.isEmpty || cols == 0 ? 'A1' : rangeRef(0, 0, rows.length - 1, cols - 1)}"/>');
    sb.write('<sheetViews><sheetView workbookViewId="0"${sh.rtl ? ' rightToLeft="1"' : ''}>');
    if (sh.header && rows.length > 1) sb.write('<pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/><selection pane="bottomLeft"/>');
    sb.write('</sheetView></sheetViews><sheetFormatPr defaultRowHeight="15"/>');
    if (cols > 0) {
      sb.write('<cols>');
      for (var c = 0; c < cols; c++) {
        var w = 6;
        for (final r in rows) {
          if (c < r.length && r[c].length > w) w = r[c].length;
        }
        sb.write('<col min="${c + 1}" max="${c + 1}" width="${(w.clamp(6, 60) * 1.2 + 2).toStringAsFixed(1)}" customWidth="1"/>');
      }
      sb.write('</cols>');
    }
    sb.write('<sheetData>');
    for (var r = 0; r < rows.length; r++) {
      sb.write('<row r="${r + 1}">');
      for (var c = 0; c < cols; c++) {
        final v = c < rows[r].length ? _western(rows[r][c]) : '';
        final ref = a1(r, c);
        final style = sh.highlights.contains(r * 100000 + c) ? 4 : (sh.header && r == 0 ? 1 : (sh.boldRows.contains(r) ? 3 : 2));
        if (v.isEmpty) {
          sb.write('<c r="$ref" s="$style"/>');
        } else if (v.startsWith('=') && v.length > 1) {
          sb.write('<c r="$ref" s="$style"><f>${_esc(v.substring(1))}</f></c>');
        } else if (isNumberText(v)) {
          sb.write('<c r="$ref" s="$style"><v>$v</v></c>');
        } else {
          sb.write('<c r="$ref" s="$style" t="inlineStr"><is><t xml:space="preserve">${_esc(v)}</t></is></c>');
        }
      }
      sb.write('</row>');
    }
    sb.write('</sheetData>');
    if (sh.header && rows.length > 1 && cols > 0) sb.write('<autoFilter ref="${rangeRef(0, 0, rows.length - 1, cols - 1)}"/>');
    sb.write('<pageMargins left="0.7" right="0.7" top="0.75" bottom="0.75" header="0.3" footer="0.3"/></worksheet>');
    add('xl/worksheets/sheet${i + 1}.xml', sb.toString());
  }
  return ZipEncoder().encodeBytes(a);
}
