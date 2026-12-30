import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import '../excel/excel_ops.dart' show refreshWorkbookValues;

import '../checker/checker.dart' show CellEdit;
import '../ole/xls_writer.dart';
import '../output_style.dart';
import '../ooxml/package.dart';
import '../ooxml/xlsx_parser.dart' show colName, colIndexOfRef;
import 'table_source.dart';
import 'xlsx_builder.dart';

/// لون التظليل للخلايا المعدّلة (أصفر).
const highlightRgb = 'FFFF00';

/// يطبّق التعديلات على نسخة من الملف ويحافظ على باقي محتواه وتنسيقه كما هو.
Uint8List applyEdits(TableFile f, List<CellEdit> edits, {bool highlight = true}) {
  // القيم الي يكتبها نيكسا تنكتب بشكل الأرقام المختار بالإعدادات
  // القيمة الجديدة تمشي ويه شكل الأرقام الي بالخلية الأصلية (حتى ما يصير عمود نصه ١٢٣ ونصه 123)
  // وإذا الخلية بلا أرقام (مثل "عريف" أو فارغة) تمشي ويه باقي العمود
  String original(CellEdit e) {
    for (final s in f.sheets) {
      if (s.index != e.sheetIndex || s.colOffset != 0) continue;
      final own = e.row < s.rows.length && e.col < s.rows[e.row].length ? s.rows[e.row][e.col] : '';
      if (RegExp(r'[0-9\u0660-\u0669]').hasMatch(own)) return own;
      var ar = 0, en = 0;
      for (final r in s.rows) {
        if (e.col >= r.length) continue;
        final v = r[e.col];
        if (RegExp(r'[\u0660-\u0669]').hasMatch(v)) ar++;
        if (RegExp(r'[0-9]').hasMatch(v)) en++;
      }
      if (ar > en) return '٠';
      if (en > ar) return '0';
      return own;
    }
    return '';
  }
  edits = [
    for (final e in edits)
      if (e.keepValue)
        e
      else
        CellEdit(sheetIndex: e.sheetIndex, row: e.row, col: e.col, value: matchDigits(e.value, original(e)))
  ];
  switch (f.kind) {
    case SourceKind.xlsx:
      return editXlsx(f.bytes, edits, highlight: highlight);
    case SourceKind.docx:
      return editDocx(f.bytes, edits, highlight: highlight);
    case SourceKind.csv:
      final s = f.sheets.first;
      final rows = [for (final r in s.rows) [...r]];
      for (final e in edits) {
        if (e.keepValue) continue; // CSV ما بيه ألوان
        while (rows.length <= e.row) {
          rows.add(List.filled(rows.isEmpty ? 0 : rows.first.length, ''));
        }
        while (rows[e.row].length <= e.col) {
          rows[e.row].add('');
        }
        rows[e.row][e.col] = e.value;
      }
      return encodeCsv(rows);
    case SourceKind.xls:
      // نعدّل ملف xls نفسه بمكانه (كل تنسيقه يبقى). إذا ما صار (مشفّر أو صيغة قديمة جداً)
      // نطلع نسخة xlsx بنفس الأوراق والقيم والتعديلات مظللة.
      try {
        return editXlsInPlace(
          f.bytes,
          [
            for (final e in edits)
              XlsCellEdit(
                sheet: e.sheetIndex,
                row: e.row,
                col: e.col,
                value: e.keepValue ? null : e.value,
                number: e.keepValue || !RegExp(r'^-?\d+(\.\d+)?$').hasMatch(e.value.trim())
                    ? null
                    : double.parse(e.value.trim()),
              ),
          ],
          highlight: highlight,
        );
      } catch (_) {}
      final sheets = [for (final s in f.sheets) (s.name, [for (final r in s.rows) [...r]])];
      final marks = <int, Set<int>>{};
      for (final e in edits) {
        final rows = sheets[e.sheetIndex].$2;
        while (rows.length <= e.row) {
          rows.add(<String>[]);
        }
        while (rows[e.row].length <= e.col) {
          rows[e.row].add('');
        }
        if (!e.keepValue) rows[e.row][e.col] = e.value;
        if (highlight) (marks[e.sheetIndex] ??= {}).add(e.row * 100000 + e.col);
      }
      return buildXlsx(sheets, highlights: marks, boldHeader: false);
    case SourceKind.image:
      throw UnsupportedError('لا يمكن الكتابة على الصور');
  }
}

/// CSV بترميز UTF-8 مع BOM حتى إكسل يفتح العربي صح.
Uint8List encodeCsv(List<List<String>> rows) {
  String q(String raw) {
    final v = outDigits(raw);
    return (v.contains(',') || v.contains('"') || v.contains('\n') || v.contains('\r'))
          ? '"${v.replaceAll('"', '""')}"'
          : v;
  }
  final text = rows.map((r) => r.map(q).join(',')).join('\r\n');
  return Uint8List.fromList([0xEF, 0xBB, 0xBF, ...utf8.encode(text)]);
}

// ======================= إكسل =======================

/// يعدّل خلايا ملف xlsx بمكانها (القيمة تصير نص، والخلية تتظلل).
Uint8List editXlsx(Uint8List bytes, List<CellEdit> edits, {bool highlight = true}) {
  final archive = ZipDecoder().decodeBytes(bytes);
  final pkg = OoxmlPackage(bytes);
  const wbPath = 'xl/workbook.xml';
  final wb = pkg.xml(wbPath)!;
  final wbRels = pkg.rels(wbPath);
  final sheetPaths = <String>[];
  for (final s in descendantsNamed(wb, 'sheet')) {
    String? rid;
    for (final a in s.attributes) {
      if (a.name.local == 'id') rid = a.value;
    }
    sheetPaths.add(rid == null ? '' : (wbRels[rid] ?? ''));
  }

  final replaced = <String, Uint8List>{};

  // التنسيقات: نضيف لون تظليل ونستنسخ تنسيق كل خلية مع اللون
  final stylesPath = wbRels.values.firstWhere((p) => p.endsWith('styles.xml'), orElse: () => '');
  XmlDocument? styles = stylesPath.isEmpty ? null : pkg.xml(stylesPath);
  final cloneOf = <int, int>{};
  int? fillId;
  XmlElement? cellXfs;
  if (highlight && styles != null) {
    final fills = descendantsNamed(styles, 'fills').firstOrNull;
    cellXfs = descendantsNamed(styles, 'cellXfs').firstOrNull;
    if (fills != null && cellXfs != null) {
      final fill = _el(fills, 'fill');
      final pattern = _el(fills, 'patternFill')..attributes.add(XmlAttribute(XmlName('patternType'), 'solid'));
      final fg = _el(fills, 'fgColor')..attributes.add(XmlAttribute(XmlName('rgb'), 'FF$highlightRgb'));
      final bg = _el(fills, 'bgColor')..attributes.add(XmlAttribute(XmlName('indexed'), '64'));
      pattern.children.addAll([fg, bg]);
      fill.children.add(pattern);
      fills.children.add(fill);
      fillId = childrenNamed(fills, 'fill').length - 1;
      _setAttr(fills, 'count', '${fillId + 1}');
    }
  }

  int styleFor(int base) {
    if (fillId == null || cellXfs == null) return base;
    return cloneOf.putIfAbsent(base, () {
      final xfs = childrenNamed(cellXfs!, 'xf').toList();
      final src = base < xfs.length ? xfs[base] : xfs.first;
      final c = src.copy();
      _setAttr(c, 'fillId', '$fillId');
      _setAttr(c, 'applyFill', '1');
      cellXfs.children.add(c);
      final n = childrenNamed(cellXfs, 'xf').length;
      _setAttr(cellXfs, 'count', '$n');
      return n - 1;
    });
  }

  var removedFormula = false;
  var valueChanged = false;
  final bySheet = <int, List<CellEdit>>{};
  for (final e in edits) {
    (bySheet[e.sheetIndex] ??= []).add(e);
  }
  for (final entry in bySheet.entries) {
    final path = entry.key < sheetPaths.length ? sheetPaths[entry.key] : '';
    if (path.isEmpty) continue;
    final doc = pkg.xml(path);
    if (doc == null) continue;
    final sheetData = descendantsNamed(doc, 'sheetData').first;
    for (final e in entry.value) {
      final row = _findOrCreateRow(sheetData, e.row + 1);
      final cell = _findOrCreateCell(row, e.row + 1, e.col);
      if (childNamed(cell, 'f') != null) removedFormula = true;
      final base = int.tryParse(attr(cell, 's') ?? '') ?? 0;
      if (e.keepValue) {
        // تظليل بس: القيمة والمعادلة تبقى مثل ما هي
        if (highlight) _setAttr(cell, 's', '${styleFor(base)}');
        continue;
      }
      valueChanged = true;
      // خلية رقمية والقيمة الجديدة رقم: تبقى رقم (حتى تنسيق الرقم والمعادلات الي تعتمد عليها تبقى شغالة)
      final wasNumber = (attr(cell, 't') == null || attr(cell, 't') == 'n') && childNamed(cell, 'v') != null;
      final asNumber = wasNumber && RegExp(r'^-?\d+(\.\d+)?$').hasMatch(e.value.trim());
      cell.children.clear();
      if (highlight) _setAttr(cell, 's', '${styleFor(base)}');
      if (asNumber) {
        cell.attributes.removeWhere((a) => a.name.local == 't');
        cell.children.add(_el(cell, 'v')..children.add(XmlText(e.value.trim())));
        continue;
      }
      _setAttr(cell, 't', 'inlineStr');
      final isEl = _el(cell, 'is');
      final t = _el(cell, 't');
      t.attributes.add(XmlAttribute(_qn('space', 'xml'), 'preserve'));
      t.children.add(XmlText(e.value));
      isEl.children.add(t);
      cell.children.add(isEl);
    }
    replaced[path] = Uint8List.fromList(utf8.encode(doc.toXmlString()));
  }
  if (styles != null && stylesPath.isNotEmpty && fillId != null) {
    replaced[stylesPath] = Uint8List.fromList(utf8.encode(styles.toXmlString()));
  }

  // إذا شلنا معادلة نحذف سلسلة الحساب حتى إكسل ما يشتكي
  final drop = <String>{};
  if (removedFormula) {
    final calc = wbRels.entries.where((e) => e.value.endsWith('calcChain.xml')).toList();
    if (calc.isNotEmpty) {
      drop.add(calc.first.value);
      final relsDoc = pkg.xml('xl/_rels/workbook.xml.rels')!;
      for (final r in descendantsNamed(relsDoc, 'Relationship').toList()) {
        if (attr(r, 'Id') == calc.first.key) r.parent?.children.remove(r);
      }
      replaced['xl/_rels/workbook.xml.rels'] = Uint8List.fromList(utf8.encode(relsDoc.toXmlString()));
      final ct = pkg.xml('[Content_Types].xml')!;
      for (final o in descendantsNamed(ct, 'Override').toList()) {
        if ((attr(o, 'PartName') ?? '').endsWith('calcChain.xml')) o.parent?.children.remove(o);
      }
      replaced['[Content_Types].xml'] = Uint8List.fromList(utf8.encode(ct.toXmlString()));
    }
  }
  final out = _rezip(archive, replaced, drop);
  if (!valueChanged) return out;
  // المعادلات المعتمدة على الخلايا المعدّلة تُحدَّث قيمها المحفوظة
  try {
    return refreshWorkbookValues(out);
  } catch (_) {
    return out;
  }
}

XmlElement _findOrCreateRow(XmlElement sheetData, int r) {
  XmlElement? after;
  for (final row in childrenNamed(sheetData, 'row')) {
    final n = int.tryParse(attr(row, 'r') ?? '') ?? 0;
    if (n == r) return row;
    if (n < r) after = row;
    if (n > r) break;
  }
  final row = _el(sheetData, 'row');
  row.attributes.add(XmlAttribute(XmlName('r'), '$r'));
  final idx = after == null ? 0 : sheetData.children.indexOf(after) + 1;
  sheetData.children.insert(idx, row);
  return row;
}

XmlElement _findOrCreateCell(XmlElement row, int r, int c) {
  final ref = '${colName(c)}$r';
  XmlElement? after;
  for (final cell in childrenNamed(row, 'c')) {
    final cr = attr(cell, 'r');
    final ci = cr == null ? -1 : colIndexOfRef(cr);
    if (ci == c) return cell;
    if (ci < c) after = cell;
    if (ci > c) break;
  }
  final cell = _el(row, 'c');
  cell.attributes.add(XmlAttribute(XmlName('r'), ref));
  final idx = after == null ? 0 : row.children.indexOf(after) + 1;
  row.children.insert(idx, cell);
  // نشيل spans لأن صار عدد الخلايا مختلف (إكسل يحسبها من جديد)
  row.attributes.removeWhere((a) => a.name.local == 'spans');
  return cell;
}

/// عنصر جديد بنفس بادئة الأب (حتى يبقى بنفس namespace).
XmlElement _el(XmlElement parent, String local) =>
    XmlElement(_qn(local, parent.name.prefix));

void _setAttr(XmlElement e, String local, String value) {
  final i = e.attributes.indexWhere((a) => a.name.local == local && a.name.prefix == null);
  final attr = XmlAttribute(XmlName(local), value);
  if (i >= 0) {
    e.attributes[i] = attr;
  } else {
    e.attributes.add(attr);
  }
}

// ======================= وورد =======================

/// يعدّل خلايا جداول وورد بمكانها: نفس تنسيق أول كلمة بالخلية، وتظليل أصفر.
/// sheetIndex = رقم الجدول بترتيب ظهوره (نفس ترتيب [docxTables]).
Uint8List editDocx(Uint8List bytes, List<CellEdit> edits, {bool highlight = true}) {
  final archive = ZipDecoder().decodeBytes(bytes);
  final pkg = OoxmlPackage(bytes);
  const path = 'word/document.xml';
  final doc = pkg.xml(path)!;
  final tables = descendantsNamed(doc, 'tbl').toList();
  for (final e in edits) {
    if (e.sheetIndex >= tables.length) continue;
    final rows = childrenNamed(tables[e.sheetIndex], 'tr').toList();
    if (e.row >= rows.length) continue;
    // نفس شبكة القراءة (الخلايا المدموجة تاخذ أكثر من عمود)
    XmlElement? tc;
    for (final c in docxRowCells(rows[e.row])) {
      if (e.col >= c.start && e.col < c.start + c.span) tc = c.tc;
    }
    if (tc == null) continue;
    if (e.keepValue) {
      if (highlight) shadeDocxCell(tc);
    } else {
      setDocxCellText(tc, e.value, highlight: highlight);
    }
  }
  return _rezip(archive, {path: Uint8List.fromList(utf8.encode(doc.toXmlString()))}, const {});
}

/// ترتيب عناصر tcPr حسب معيار Office (حتى ملف وورد ما يطلع تالف).
const _tcPrOrder = [
  'cnfStyle', 'tcW', 'gridSpan', 'hMerge', 'vMerge', 'tcBorders', 'shd', 'noWrap', 'tcMar',
  'textDirection', 'tcFitText', 'vAlign', 'hideMark', 'headers', 'cellIns', 'cellDel', 'cellMerge',
  'tcPrChange',
];

void setDocxCellText(XmlElement tc, String value, {bool highlight = true}) {
  final prefix = tc.name.prefix;
  XmlElement w(String local) => XmlElement(_qn(local, prefix));

  final paras = childrenNamed(tc, 'p').toList();
  final first = paras.isNotEmpty ? paras.first : null;
  final pPr = first == null ? null : childNamed(first, 'pPr')?.copy();
  XmlElement? rPr;
  if (first != null) {
    final r = descendantsNamed(first, 'r').firstOrNull;
    rPr = r == null ? null : childNamed(r, 'rPr')?.copy();
  }
  for (final p in paras) {
    tc.children.remove(p);
  }
  final lines = value.split('\n');
  for (final line in lines) {
    final p = w('p');
    if (pPr != null) p.children.add(pPr.copy());
    final r = w('r');
    if (rPr != null) r.children.add(rPr.copy());
    final t = w('t');
    t.attributes.add(XmlAttribute(_qn('space', 'xml'), 'preserve'));
    t.children.add(XmlText(line));
    r.children.add(t);
    p.children.add(r);
    tc.children.add(p);
  }

  if (highlight) shadeDocxCell(tc);
}

/// يلون خلية جدول وورد بالأصفر بدون ما يمس كلامها.
void shadeDocxCell(XmlElement tc) {
  final prefix = tc.name.prefix;
  XmlElement w(String local) => XmlElement(_qn(local, prefix));
  XmlAttribute wa(String local, String v) => XmlAttribute(_qn(local, prefix), v);
  {
    var tcPr = childNamed(tc, 'tcPr');
    if (tcPr == null) {
      tcPr = w('tcPr');
      tc.children.insert(0, tcPr);
    }
    tcPr.children.removeWhere((n) => n is XmlElement && n.localName == 'shd');
    final shd = w('shd')
      ..attributes.addAll([wa('val', 'clear'), wa('color', 'auto'), wa('fill', highlightRgb)]);
    final shdPos = _tcPrOrder.indexOf('shd');
    var insertAt = tcPr.children.length;
    for (var i = 0; i < tcPr.children.length; i++) {
      final n = tcPr.children[i];
      if (n is XmlElement && _tcPrOrder.indexOf(n.localName) > shdPos) {
        insertAt = i;
        break;
      }
    }
    tcPr.children.insert(insertAt, shd);
  }
}

// ======================= مشترك =======================

/// اسم مؤهل مثل w:t (يتوافق مع نسخة مكتبة xml الحالية).
XmlName _qn(String local, String? prefix) => XmlName(prefix == null ? local : '$prefix:$local');

Uint8List _rezip(Archive src, Map<String, Uint8List> replaced, Set<String> drop) {
  final out = Archive();
  for (final f in src.files) {
    if (!f.isFile || drop.contains(f.name)) continue;
    final data = replaced[f.name] ?? f.readBytes() ?? Uint8List(0);
    out.add(ArchiveFile.bytes(f.name, data));
  }
  return ZipEncoder().encodeBytes(out);
}
