import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import '../../excel/excel_ops.dart' show refreshCachedValues;
import '../../excel/formula_refs.dart' show a1, parseRange, rangeRef, shiftFormula;
import '../../excel/sheet_objects.dart' show drawingPath;
import '../../excel/xlsx_edit.dart';
import '../../excel/xlsx_pkg.dart';
import '../../excel/xlsx_styles.dart';
import '../../ooxml/package.dart';
import '../../safe_zip.dart';
import '../../tables/table_source.dart' show docxRowCells;
import '../../tables/table_writer.dart' show setDocxCellText;
import '../archive_excel.dart' show excelDateSerial;
import '../archive_text.dart';
import 'other_analyze.dart';
import 'other_forms.dart';

/// يملأ النموذج الأصلي نفسه بشكله: صف لكل إدخال في الجدول (وما تحته ينزل معه)، أو فراغات الاستمارة لإدخال واحد [only].
Uint8List renderOther(OtherForm f, Uint8List template, {OtherEntry? only}) => f.word ? _docx(f, template, only) : _xlsx(f, template, only);

Map<String, String> _values(OtherForm f, OtherEntry? e) => {...f.head, if (e != null) ...e.values};

// ───── الكتابة في فراغات النص ─────

/// النص بعد ملء فراغاته: (بداية، نهاية، ما يُكتب).
List<(int, int, String)> _fill(String text, Map<int, (OtherField, String)> by) {
  final out = <(int, int, String)>[], all = blanksIn(text);
  for (final (n, b) in all.indexed) {
    final x = by[n];
    if (x == null || x.$2.isEmpty) continue;
    final v = x.$2.replaceAll(RegExp(r'\s*\n\s*'), ' ');
    if (b.options.isNotEmpty) {
      // علامة في المربع المختار
      final i = b.options.indexWhere((o) => arabicKey(o) == arabicKey(v)), m = RegExp(r'[□☐▢◻⬜]|\(\s{1,6}\)|\[\s{0,6}\]').allMatches(text).where((m) => m.start >= b.start && m.end <= b.end).toList();
      if (i >= 0 && i < m.length) out.add((m[i].start, m[i].end, m[i][0]!.startsWith('(') ? '(✓)' : (m[i][0]!.startsWith('[') ? '[✓]' : '☑')));
      continue;
    }
    final before = b.start > 0 ? text[b.start - 1] : ' ', after = b.end < text.length ? text[b.end] : ' ';
    final paren = text.substring(b.start, b.end).startsWith('(');
    // الفراغات حول النقاط كانت للكتابة باليد
    var a = b.start, z = b.end;
    while (a > 1 && text[a - 1] == ' ' && text[a - 2] == ' ') {
      a--;
    }
    while (z < text.length - 1 && text[z] == ' ' && text[z + 1] == ' ') {
      z++;
    }
    out.add((a, z, paren ? '($v)' : '${before.trim().isEmpty ? '' : ' '}$v${after.trim().isEmpty ? '' : ' '}'));
  }
  return out;
}

String _filled(String text, List<(int, int, String)> edits) {
  var s = text;
  for (final (a, b, v) in edits.reversed) {
    s = s.replaceRange(a, b, v);
  }
  return s;
}

/// يكتب في قطع الفقرة نفسها: خط كل كلمة يبقى كما هو.
void _writePara(XmlElement p, List<(int, int, String)> edits) {
  if (edits.isEmpty) return;
  final ts = descendantsNamed(p, 't').toList(), at = <int>[];
  var n = 0;
  for (final t in ts) {
    at.add(n);
    n += t.innerText.length;
  }
  final now = [for (final t in ts) t.innerText];
  for (final (a, b, v) in edits.reversed) {
    var put = false;
    for (var i = ts.length - 1; i >= 0; i--) {
      final s = at[i], len = ts[i].innerText.length, e = s + len;
      if (a == b ? !(a == e && i == ts.lastIndexWhere((t) => t.innerText.isNotEmpty)) : e <= a || s >= b) continue;
      final x = math.max(0, a - s), y = math.min(len, b - s), first = a >= s;
      now[i] = now[i].replaceRange(x, math.max(x, y), first ? v : '');
      if (first) put = true;
    }
    if (!put && ts.isNotEmpty) now[now.length - 1] = '${now.last}$v';
  }
  for (final (i, t) in ts.indexed) {
    if (t.innerText == now[i]) continue;
    t.children
      ..clear()
      ..add(XmlText(now[i]));
    if (t.name.prefix == 'w') t.setAttribute('xml:space', 'preserve');
  }
}

/// أماكن الفراغات مجمّعة: السطر ← (رقم الفراغ ← الخانة وقيمتها).
Map<String, Map<int, (OtherField, String)>> _spots(OtherForm f, Map<String, String> v) {
  final out = <String, Map<int, (OtherField, String)>>{};
  for (final x in f.fields) {
    if (x.col >= 0 || x.hidden) continue;
    final val = (v[x.id] ?? x.preset).trim(), cut = x.at.lastIndexOf(':'), key = x.at.substring(0, cut), n = x.at.substring(cut + 1);
    if (val.isNotEmpty) (out[key] ??= {})[n == 'e' ? -1 : int.parse(n)] = (x, val);
  }
  return out;
}

// ───── وورد ─────

Uint8List _docx(OtherForm f, Uint8List template, OtherEntry? only) {
  const path = 'word/document.xml';
  final doc = OoxmlPackage(template).xml(path)!;
  // الفراغات أولاً: أرقام الفقرات محسوبة على النموذج الأصلي قبل زيادة الصفوف
  final spots = _spots(f, _values(f, only)), paras = docxParas(doc);
  final tbl = f.table ? descendantsNamed(doc, 'tbl').elementAtOrNull(f.sheet) : null;
  for (final e in spots.entries) {
    final i = int.parse(e.key.split(':')[1]);
    if (i >= paras.length) continue;
    final p = paras[i], text = paraText(p), whole = e.value[-1];
    if (whole != null) {
      final tc = p.ancestors.whereType<XmlElement>().where((a) => a.localName == 'tc').firstOrNull;
      if (tc != null) setDocxCellText(tc, whole.$2, highlight: false);
      continue;
    }
    final edits = _fill(text, e.value);
    _writePara(p, edits);
    // نسخة مربع النص للبرامج القديمة
    for (final q in descendantsNamed(doc, 'Fallback').expand((x) => descendantsNamed(x, 'p')).toList()) {
      if (paraText(q) == text) _writePara(q, edits);
    }
  }
  if (tbl != null) _docxRows(f, tbl);
  final out = Archive();
  for (final x in openZip(template).files) {
    out.add(x.name == path ? ArchiveFile.bytes(path, utf8.encode(doc.toXmlString())) : x);
  }
  return Uint8List.fromList(ZipEncoder().encodeBytes(out));
}

void _docxRows(OtherForm f, XmlElement tbl) {
  final live = f.live, first = f.headerRow + 1;
  var trs = childrenNamed(tbl, 'tr').toList();
  if (trs.length <= f.headerRow) return;
  final model = (f.rows > 0 && first < trs.length ? trs[first] : trs[f.headerRow]).copy();
  for (final h in descendantsNamed(model, 'tblHeader').toList()) {
    h.parent?.children.remove(h);
  }
  // صف الكتابة بلا دمج نازل من فوقه
  for (final m in descendantsNamed(model, 'vMerge').toList()) {
    m.parent?.children.remove(m);
  }
  // معرّفات الفقرات لا تتكرر
  void fresh(XmlElement e) {
    for (final x in e.descendants.whereType<XmlElement>()) {
      x.attributes.removeWhere((a) => a.name.local == 'paraId' || a.name.local == 'textId');
    }
  }

  var have = math.min(f.rows, trs.length - first);
  if (have < live.length) {
    var at = tbl.children.indexOf(have > 0 ? trs[first + have - 1] : trs[f.headerRow]);
    for (; have < live.length; have++) {
      final c = model.copy();
      fresh(c);
      tbl.children.insert(++at, c);
    }
    trs = childrenNamed(tbl, 'tr').toList();
  }
  final cols = [for (final x in f.fields) if (x.col >= 0) x];
  for (var i = 0; i < have; i++) {
    final e = i < live.length ? live[i] : null;
    final cells = {for (final c in docxRowCells(trs[first + i])) c.start: c.tc};
    for (final x in cols) {
      final tc = cells[x.col];
      if (tc == null) continue;
      // التسلسل المطبوع في الصفوف الفارغة يبقى
      if (e == null && x.type == OtherType.seq) continue;
      final v = e == null ? '' : (x.type == OtherType.seq ? screenDigits('${i + 1}') : (e.values[x.id] ?? x.preset));
      if (docxPlain(tc) != v) setDocxCellText(tc, v, highlight: false);
    }
  }
}

// ───── إكسل ─────

Uint8List _xlsx(OtherForm f, Uint8List template, OtherEntry? only) {
  final pkg = XlsxPkg(template), s = pkg.sheet(f.sheet), st = XStyles(pkg);
  final spots = _spots(f, _values(f, only));
  final dp = drawingPath(s), dx = dp == null ? null : pkg.xml(dp), paras = dx == null ? const <XmlElement>[] : docxParas(dx);
  for (final e in spots.entries) {
    final k = e.key.split(':');
    if (k[0] == 'd') {
      final i = int.parse(k[1]);
      if (i < paras.length) _writePara(paras[i], _fill(paraText(paras[i]), e.value));
      continue;
    }
    final r = int.parse(k[1]), c = int.parse(k[2]), old = s.cell(r, c), whole = e.value[-1];
    s.set(r, c, whole != null ? xlsxValue(whole.$1, whole.$2, st, old?.style) : XCell.ofText(_filled(old?.text ?? '', _fill(old?.text ?? '', e.value)), style: old?.style));
  }
  if (f.table) _xlsxRows(f, s, st, dx);
  refreshCachedValues(s);
  s.write();
  pkg.invalidateCalc();
  return pkg.save();
}

/// رقم أو تاريخ حقيقي حين يكون كذلك (فتعمل المعادلات والفرز)، وإلا نص كما كُتب: رقم الهوية لا تضيع أصفاره.
XCell xlsxValue(OtherField f, String v, XStyles st, int? style) {
  final t = westernDigits(v.trim()), fmt = style == null ? 'General' : st.look(style).numFmt;
  if (f.type == OtherType.number && fmt != '@') {
    final n = num.tryParse(t.replaceAll(RegExp(r'[,٬\s]'), '').replaceAll('٫', '.'));
    if (n != null && '$n'.length <= 15) return XCell.ofNum(n, style: style);
  }
  if (f.type == OtherType.date && isDateFormat(fmt)) {
    final n = excelDateSerial(t);
    if (n != null) return XCell.ofNum(n, style: style);
  }
  return XCell.ofText(v, style: style);
}

void _xlsxRows(OtherForm f, XSheet s, XStyles st, XmlDocument? drawing) {
  final live = f.live, first = f.headerRow + 1, have = math.max(1, f.rows), add = math.max(0, live.length - have);
  final merges = [for (final m in s.merges) if (parseRange(m) case final a? when a.$1 == first && a.$3 == first && a.$4 > a.$2) (a.$2, a.$4)];
  if (f.rows == 0) s.rows[first] = (s.rows[first] ?? s.rows[f.headerRow])?.copy() ?? XRow([], {});
  if (f.rows == 0) {
    for (final c in s.rows[first]!.cells.values) {
      c
        ..kind = XKind.empty
        ..text = ''
        ..formula = null;
    }
  }
  final model = (s.rows[first] ?? XRow([], {})).copy();
  if (add > 0) {
    // الإضافة بعد أول صف: مجموع العمود تحت الجدول يتسع معها وحده، والتواقيع تنزل
    final at = first + 1;
    insertRows(s, at, add);
    for (var i = 0; i < add; i++) {
      final row = model.copy();
      for (final c in row.cells.entries) {
        if (c.value.formula != null) {
          c.value.formula = shiftFormula(c.value.formula!, i + 1, 0);
        } else {
          c.value
            ..kind = XKind.empty
            ..text = '';
        }
      }
      s.rows[at + i] = row;
    }
    if (merges.isNotEmpty) s.setMerges([...s.merges, for (var i = 0; i < add; i++) for (final m in merges) rangeRef(at + i, m.$1, at + i, m.$2)]);
    if (have == 1) {
      // كان المجموع على صف واحد: يشمل الجديد
      for (final r in s.rows.entries.where((r) => r.key > first + add)) {
        for (final c in r.value.cells.values) {
          if (c.formula == null) continue;
          c.formula = c.formula!.replaceAllMapped(RegExp(r'(\$?[A-Z]{1,3}\$?)' '${first + 1}' r':(\$?[A-Z]{1,3}\$?)' '${first + 1}' r'(?!\d)'), (m) => '${m[1]}${first + 1}:${m[2]}${first + 1 + add}');
        }
      }
    }
    // القوائم المنسدلة والتنسيق الشرطي على صف واحد تمتد للجديد
    for (final e in s.doc.rootElement.descendants.whereType<XmlElement>().where((e) => const {'dataValidation', 'conditionalFormatting'}.contains(e.localName))) {
      final q = (e.getAttribute('sqref') ?? '').split(' ');
      e.setAttribute('sqref', [for (final p in q) if (parseRange(p) case final a? when a.$1 == first && a.$3 == first) rangeRef(first, a.$2, first + add, a.$4) else p].join(' '));
    }
    for (final a in drawing?.rootElement.childElements ?? const <XmlElement>[]) {
      for (final k in const ['from', 'to']) {
        final row = a.childElements.where((x) => x.localName == k).firstOrNull?.childElements.where((x) => x.localName == 'row').firstOrNull, n = int.tryParse(row?.innerText ?? '');
        if (row == null || n == null || n < at) continue;
        row.children
          ..clear()
          ..add(XmlText('${n + add}'));
      }
    }
    _printArea(s, at, add);
  }
  final cols = [for (final x in f.fields) if (x.col >= 0) x], widths = _widths(s), rowsN = math.max(have, live.length);
  for (var i = 0; i < rowsN; i++) {
    final r = first + i, e = i < live.length ? live[i] : null;
    var tall = false;
    for (final x in cols) {
      final old = s.cell(r, x.col);
      if (old?.formula != null) continue;
      if (e == null && x.type == OtherType.seq) continue;
      final style = old?.style ?? model.cells[x.col]?.style;
      if (x.type == OtherType.seq) {
        s.set(r, x.col, XCell.ofNum(i + 1, style: style));
        continue;
      }
      final v = e == null ? '' : (e.values[x.id] ?? x.preset);
      if (v.isEmpty && (old == null || old.isBlank)) continue;
      s.set(r, x.col, v.isEmpty ? XCell(XKind.empty, '', style: style) : xlsxValue(x, v, st, style));
      final span = merges.where((m) => m.$1 == x.col).firstOrNull;
      var w = 0.0;
      for (var c = x.col; c <= (span?.$2 ?? x.col); c++) {
        w += widths[c] ?? 9;
      }
      if (v.contains('\n') || v.length > w * 1.05) tall = true;
    }
    // نص أطول من الخلية: ارتفاع الصف يُترك لإكسل بدل أن ينقص الكلام
    if (tall) s.rows[r]?.attrs.removeWhere((a) => a.name.local == 'ht' || a.name.local == 'customHeight');
  }
}

Map<int, double> _widths(XSheet s) => {
      for (final c in s.doc.rootElement.childElements.where((e) => e.localName == 'cols').expand((e) => e.childElements))
        for (var i = int.tryParse(c.getAttribute('min') ?? '') ?? 1; i <= math.min(int.tryParse(c.getAttribute('max') ?? '') ?? 0, 300); i++) i - 1: double.tryParse(c.getAttribute('width') ?? '') ?? 9,
    };

/// منطقة الطباعة تتسع مع الصفوف الجديدة.
void _printArea(XSheet s, int at, int add) {
  for (final d in s.pkg.workbook.descendants.whereType<XmlElement>().where((e) => e.localName == 'definedName' && e.getAttribute('name') == '_xlnm.Print_Area' && e.getAttribute('localSheetId') == '${s.index}').toList()) {
    final m = RegExp(r'^(.*!)\$?([A-Z]+)\$?(\d+):\$?([A-Z]+)\$?(\d+)$').firstMatch(d.innerText.trim());
    if (m == null || int.parse(m[5]!) < at) continue;
    d.children
      ..clear()
      ..add(XmlText('${m[1]}\$${m[2]}\$${m[3]}:\$${m[4]}\$${int.parse(m[5]!) + add}'));
  }
}

/// خلية للعرض في المعاينة («B4»).
String spotName(OtherField f) {
  final k = f.at.split(':');
  return k[0] == 'x' ? a1(int.parse(k[1]), int.parse(k[2])) : '';
}
