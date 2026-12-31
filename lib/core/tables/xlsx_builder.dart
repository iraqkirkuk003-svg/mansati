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

/// شكل ورقة: الصفوف التي هي جدول بحدود (الصف ← عدد أعمدته)، ومنها صفوف العناوين، والخلايا المدموجة (صف، عمود، آخر صف، آخر عمود).
class SheetLook {
  const SheetLook({this.table = const {}, this.head = const {}, this.title = const {}, this.merges = const []});
  final Map<int, int> table;
  final Set<int> head, title;
  final List<(int, int, int, int)> merges;
}

/// عرض العمود من محتواه: يسع 95% من خلاياه، والأطول يلتف.
double _width(List<List<String>> rows, int c, {Iterable<int>? only}) {
  final l = <int>[];
  for (var r = 0; r < rows.length; r++) {
    if (only != null && !only.contains(r) || c >= rows[r].length) continue;
    final v = rows[r][c];
    if (v.isNotEmpty) l.add(v.split('\n').fold(0, (a, x) => x.length > a ? x.length : a));
  }
  if (l.isEmpty) return 9;
  l.sort();
  return (l[((l.length - 1) * 0.95).round()] * 1.15 + 2).clamp(7.0, 55.0);
}

/// يبني ملف xlsx جديد من جداول (ورقة لكل جدول)، الصف الأول عريض، والورقة من اليمين لليسار، والأعمدة بعرض محتواها.
/// [grid] كل ورقة بأكثر من عمود جدول بحدود وعناوين ملوّنة ومثبّتة.
Uint8List buildXlsx(
  List<(String, List<List<String>>)> sheets, {
  bool rtl = true,
  Map<int, Set<int>> highlights = const {},
  bool boldHeader = true,
  bool grid = false,
  Map<int, SheetLook> looks = const {},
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
  // 0 عادي، 1 عريض، 2 مظلل أصفر، 3 خلية جدول، 4 عنوان جدول، 5 عنوان الورقة، 6 نص طويل ملتف
  const thin = '<left style="thin"><color rgb="FF8A8A8A"/></left><right style="thin"><color rgb="FF8A8A8A"/></right><top style="thin"><color rgb="FF8A8A8A"/></top><bottom style="thin"><color rgb="FF8A8A8A"/></bottom><diagonal/>';
  add('xl/styles.xml', '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><fonts count="3"><font><sz val="11"/><name val="Arial"/></font><font><b/><sz val="11"/><name val="Arial"/></font><font><b/><sz val="14"/><name val="Arial"/></font></fonts><fills count="4"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill><fill><patternFill patternType="solid"><fgColor rgb="FFFFFF00"/><bgColor indexed="64"/></patternFill></fill><fill><patternFill patternType="solid"><fgColor rgb="FFD9E2F3"/><bgColor indexed="64"/></patternFill></fill></fills><borders count="2"><border><left/><right/><top/><bottom/><diagonal/></border><border>$thin</border></borders><cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs><cellXfs count="7"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/><xf numFmtId="0" fontId="1" fillId="0" borderId="0" xfId="0" applyFont="1"/><xf numFmtId="0" fontId="0" fillId="2" borderId="0" xfId="0" applyFill="1"/><xf numFmtId="0" fontId="0" fillId="0" borderId="1" xfId="0" applyBorder="1" applyAlignment="1"><alignment vertical="center" wrapText="1"/></xf><xf numFmtId="0" fontId="1" fillId="3" borderId="1" xfId="0" applyFont="1" applyFill="1" applyBorder="1" applyAlignment="1"><alignment horizontal="center" vertical="center" wrapText="1"/></xf><xf numFmtId="0" fontId="2" fillId="0" borderId="0" xfId="0" applyFont="1"/><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0" applyAlignment="1"><alignment vertical="top" wrapText="1"/></xf></cellXfs><cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles></styleSheet>''');

  for (var i = 0; i < sheets.length; i++) {
    final rows = sheets[i].$2, nc = rows.fold(0, (a, r) => r.length > a ? r.length : a);
    final look = looks[i] ?? (grid && nc > 1 ? SheetLook(table: {for (var r = 0; r < rows.length; r++) r: nc}, head: {if (rows.isNotEmpty) 0}) : null);
    final sb = StringBuffer('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetPr><pageSetUpPr fitToPage="1"/></sheetPr>'
        '<sheetViews><sheetView workbookViewId="0"${rtl ? ' rightToLeft="1"' : ''}>${look != null && look.head.contains(0) && rows.length > 2 ? '<pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/>' : ''}</sheetView></sheetViews>');
    if (nc > 0) {
      sb.write('<cols>');
      for (var c = 0; c < nc; c++) {
        sb.write('<col min="${c + 1}" max="${c + 1}" width="${(nc == 1 ? _width(rows, c).clamp(30.0, 90.0) : _width(rows, c, only: look == null || look.table.isEmpty ? null : look.table.keys)).toStringAsFixed(1)}" customWidth="1"/>');
      }
      sb.write('</cols>');
    }
    sb.write('<sheetData>');
    for (var r = 0; r < rows.length; r++) {
      sb.write('<row r="${r + 1}">');
      final cols = look?.table[r] ?? 0, inTable = cols > 0;
      for (var c = 0; c < (cols > rows[r].length ? cols : rows[r].length); c++) {
        final v = c < rows[r].length ? outDigits(rows[r][c]) : '', ref = '${colName(c)}${r + 1}';
        final marked = highlights[i]?.contains(r * 100000 + c) ?? false;
        final st = marked
            ? 2
            : look != null
                ? (look.head.contains(r) ? 4 : (inTable ? 3 : (look.title.contains(r) ? 5 : 0)))
                : (r == 0 && boldHeader ? 1 : (nc == 1 && v.length > 80 ? 6 : 0));
        final style = st == 0 ? '' : ' s="$st"';
        if (v.isEmpty) {
          if (inTable) sb.write('<c r="$ref"$style/>');
        } else if (_asNumber(v)) {
          sb.write('<c r="$ref"$style><v>$v</v></c>');
        } else {
          sb.write('<c r="$ref" t="inlineStr"$style><is><t xml:space="preserve">${_esc(v)}</t></is></c>');
        }
      }
      sb.write('</row>');
    }
    sb.write('</sheetData>');
    if (look != null && look.merges.isNotEmpty) {
      sb.write('<mergeCells count="${look.merges.length}">${[for (final (r1, c1, r2, c2) in look.merges) '<mergeCell ref="${colName(c1)}${r1 + 1}:${colName(c2)}${r2 + 1}"/>'].join()}</mergeCells>');
    }
    // الطباعة: كل الأعمدة في عرض الصفحة، والعريض منها بالعرض
    sb.write('<pageMargins left="0.4" right="0.4" top="0.5" bottom="0.5" header="0.3" footer="0.3"/><pageSetup paperSize="9" orientation="${nc > 8 ? 'landscape' : 'portrait'}" fitToWidth="1" fitToHeight="0"/></worksheet>');
    add('xl/worksheets/sheet${i + 1}.xml', sb.toString());
  }
  return ZipEncoder().encodeBytes(a);
}
