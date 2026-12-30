import 'dart:typed_data';

import 'package:xml/xml.dart';

import '../ooxml/spreadsheet.dart' show isLegacyXls, parseSpreadsheet;
import 'excel_build.dart';
import 'formula_refs.dart';
import 'xlsx_pkg.dart';
import 'xlsx_styles.dart';

/// عمليات إكسل على الملف نفسه: تبقى التنسيقات والمعادلات وعرض الأعمدة، وتتعدل المراجع عند حذف الصفوف أو نقلها.

/// ملف xls قديم ← xlsx (القيم فقط، لأن الصيغة القديمة لا تُعدّل مباشرة).
Uint8List ensureXlsx(Uint8List bytes) {
  if (!isLegacyXls(bytes)) return bytes;
  final wb = parseSpreadsheet(bytes);
  return buildStyledXlsx([for (final s in wb.sheets) XBuildSheet(s.name, s.rows)]);
}

String normCell(String s) => s
    .replaceAll(RegExp('[\u064B-\u065F\u0670\u0640]'), '')
    .replaceAll(RegExp('[إأآٱ]'), 'ا')
    .replaceAll('ى', 'ي')
    .replaceAll('ة', 'ه')
    .replaceAllMapped(RegExp('[٠-٩]'), (m) => '${m[0]!.codeUnitAt(0) - 0x660}')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim()
    .toLowerCase();

/// صف العناوين: أول صف فيه أكثر من قيمة (العنوان الكبير المدموج فوق الجدول لا يُحسب).
int headerRow(XSheet s) {
  final rows = s.rows.keys.toList()..sort();
  final filled = {for (final r in rows.take(30)) r: s.rows[r]!.cells.values.where((c) => !c.isBlank).length};
  final widest = filled.values.fold<int>(0, (m, v) => v > m ? v : m);
  for (final r in rows.take(30)) {
    final n = filled[r]!;
    if (n == 0) continue;
    if (n >= 2 && n >= widest * 0.5) return r;
    if (widest <= 1) return r;
  }
  for (final r in rows) {
    if (s.rows[r]!.cells.values.any((c) => !c.isBlank)) return r;
  }
  return 0;
}

final _aggregate = RegExp(r'\b(SUM|AVERAGE|COUNT|COUNTA|MIN|MAX|SUBTOTAL|AGGREGATE)\s*\([^)]*:', caseSensitive: false);

/// صف إجمالي (معادلة تجميع على نطاق، أو أول خلية «المجموع/الإجمالي»).
bool isTotalRow(XSheet s, int r) {
  final row = s.rows[r];
  if (row == null) return false;
  if (row.cells.values.any((c) => c.formula != null && _aggregate.hasMatch(c.formula!))) return true;
  final first = row.cells.entries.where((e) => !e.value.isBlank).toList()..sort((a, b) => a.key.compareTo(b.key));
  return first.isNotEmpty && RegExp(r'^(المجموع|المجموع الكلي|الاجمالي|total|sum)(\s|:|$)', caseSensitive: false).hasMatch(normCell(first.first.value.text));
}

/// صفوف البيانات: بعد العناوين، بدون صفوف الإجمالي في آخر الجدول.
List<int> dataRows(XSheet s) {
  final h = headerRow(s);
  final rows = [for (final r in s.rows.keys.toList()..sort()) if (r > h) r];
  while (rows.isNotEmpty && (isTotalRow(s, rows.last) || s.rows[rows.last]!.cells.values.every((c) => c.isBlank))) {
    rows.removeLast();
  }
  return rows;
}

// ---------------- حذف صفوف وأعمدة مع تعديل المراجع ----------------

void _remapSheet(XSheet s, int? Function(int) rowMap, int? Function(int) colMap) {
  final old = Map.of(s.rows);
  s.rows.clear();
  for (final e in old.entries) {
    final nr = rowMap(e.key);
    if (nr == null) continue;
    final cells = <int, XCell>{};
    for (final c in e.value.cells.entries) {
      final nc = colMap(c.key);
      if (nc == null) continue;
      cells[nc] = c.value;
    }
    s.rows[nr] = XRow(e.value.attrs, cells);
  }
  for (final r in s.rows.values) {
    for (final c in r.cells.values) {
      if (c.formula == null) continue;
      c.formula = remapCols(remapRows(c.formula!, rowMap, s.name), colMap, s.name);
    }
  }
  // الدمج والتصفية والتنسيق الشرطي والتحقق والروابط
  s.setMerges([for (final m in s.merges) remapSqref(m, rowMap, colMap)].whereType<String>().where((m) => m.contains(':')).toList());
  final root = s.doc.rootElement;
  for (final e in root.descendants.whereType<XmlElement>().toList()) {
    for (final a in ['ref', 'sqref']) {
      final v = e.getAttribute(a);
      if (v == null || e.localName == 'mergeCell' || e.localName == 'dimension' || e.localName == 'selection' || e.localName == 'pane') continue;
      final n = remapSqref(v, rowMap, colMap);
      if (n == null) {
        e.parent?.children.remove(e);
        break;
      }
      e.setAttribute(a, n);
    }
  }
  // عرض الأعمدة يتبع العمود
  final cols = root.childElements.where((e) => e.localName == 'cols').firstOrNull;
  if (cols != null) {
    final widths = <int, XmlElement>{};
    for (final c in cols.childElements) {
      final mn = (int.tryParse(c.getAttribute('min') ?? '') ?? 1) - 1, mx = (int.tryParse(c.getAttribute('max') ?? '') ?? 1) - 1;
      for (var k = mn; k <= mx && k < mn + 300; k++) {
        final nk = colMap(k);
        if (nk != null) widths[nk] = c;
      }
    }
    cols.children.clear();
    for (final k in widths.keys.toList()..sort()) {
      final c = widths[k]!.copy();
      c.setAttribute('min', '${k + 1}');
      c.setAttribute('max', '${k + 1}');
      cols.children.add(c);
    }
    if (cols.children.isEmpty) cols.parent?.children.remove(cols);
  }
}

int? Function(int) _dropMap(Set<int> drop) {
  final sorted = drop.toList()..sort();
  return (int x) {
    if (drop.contains(x)) return null;
    var below = 0;
    for (final d in sorted) {
      if (d < x) {
        below++;
      } else {
        break;
      }
    }
    return x - below;
  };
}

int? _same(int x) => x;

void deleteRows(XSheet s, Set<int> rows) {
  if (rows.isNotEmpty) _remapSheet(s, _dropMap(rows), _same);
}

void deleteCols(XSheet s, Set<int> cols) {
  if (cols.isNotEmpty) _remapSheet(s, _same, _dropMap(cols));
}

/// يطبق [op] على الأوراق [sheets] (null = كلها) ويحفظ.
(Uint8List, int) onSheets(Uint8List bytes, List<int>? sheets, int Function(XSheet s) op) {
  final pkg = XlsxPkg(ensureXlsx(bytes));
  var total = 0;
  for (final i in sheets ?? List.generate(pkg.sheets.length, (i) => i)) {
    if (i < 0 || i >= pkg.sheets.length) continue;
    final s = pkg.sheet(i);
    total += op(s);
    refreshCachedValues(s);
    s.write();
  }
  pkg.invalidateCalc();
  return (pkg.save(), total);
}

// ---------------- التنظيف ----------------

/// يحذف الصفوف والأعمدة الفارغة تماماً. يرجع عدد ما حُذف.
int removeEmpty(XSheet s, {bool rows = true, bool cols = true}) {
  var n = 0;
  if (rows) {
    final mr = s.maxRow;
    final drop = <int>{};
    final merged = [for (final m in s.merges) parseRange(m)].whereType<(int, int, int, int)>().toList();
    for (var r = 0; r <= mr; r++) {
      final row = s.rows[r];
      final blank = row == null || row.cells.values.every((c) => c.isBlank);
      if (blank && !merged.any((m) => r > m.$1 && r <= m.$3)) drop.add(r);
    }
    // الفارغ بعد آخر صف فيه بيانات لا يُعد (لا يغير شيئاً)
    deleteRows(s, drop);
    n += drop.length;
  }
  if (cols) {
    final mc = s.maxCol;
    final drop = <int>{};
    for (var c = 0; c <= mc; c++) {
      if (s.rows.values.every((r) => r.cells[c] == null || r.cells[c]!.isBlank)) drop.add(c);
    }
    deleteCols(s, drop);
    n += drop.length;
  }
  return n;
}

/// يحذف الصفوف المكررة (بعد صف العناوين). [keys] أعمدة المقارنة (null = الصف كله). يبقى أول ظهور.
int removeDuplicates(XSheet s, {List<int>? keys}) {
  final mc = s.maxCol;
  final seen = <String>{};
  final drop = <int>{};
  for (final r in dataRows(s)) {
    final cols = keys ?? List.generate(mc + 1, (i) => i);
    final k = cols.map((c) => normCell(s.text(r, c))).join('\u0001');
    if (k.replaceAll('\u0001', '').isEmpty) continue;
    if (!seen.add(k)) drop.add(r);
  }
  deleteRows(s, drop);
  return drop.length;
}

// ---------------- الفرز ----------------

int _cmp(XCell? a, XCell? b) {
  final ae = a == null || a.isBlank, be = b == null || b.isBlank;
  if (ae || be) return ae == be ? 0 : (ae ? 1 : -1);
  final na = a.number ?? num.tryParse(a.text.trim()), nb = b.number ?? num.tryParse(b.text.trim());
  if (na != null && nb != null) return na.compareTo(nb);
  if (na != null) return -1;
  if (nb != null) return 1;
  return normCell(a.text).compareTo(normCell(b.text));
}

/// يفرز صفوف البيانات (بعد العناوين) حسب [cols] بالترتيب. الفارغ دائماً في الأسفل. يرجع عدد الصفوف.
int sortRows(XSheet s, List<(int, bool)> cols) {
  final h = headerRow(s);
  // صفوف الإجمالي في الآخر تبقى بمكانها
  final data = dataRows(s);
  if (data.length < 2) return 0;
  for (final m in s.merges) {
    final r = parseRange(m);
    if (r != null && r.$3 > h && r.$1 != r.$3) throw const FormatException('في البيانات خلايا مدموجة عمودياً: افصلها أولاً ثم افرز');
  }
  // الصفوف المتتالية من أول صف بيانات (الفراغات تبقى بمكانها في الأسفل)
  final order = [...data]
    ..sort((x, y) {
      for (final (c, asc) in cols) {
        final ax = s.cell(x, c), ay = s.cell(y, c);
        final ex = ax == null || ax.isBlank, ey = ay == null || ay.isBlank;
        if (ex != ey) return ex ? 1 : -1;
        final v = _cmp(ax, ay);
        if (v != 0) return asc ? v : -v;
      }
      return x.compareTo(y);
    });
  final old = {for (final r in data) r: s.rows[r]!};
  for (final r in data) {
    s.rows.remove(r);
  }
  // الصفوف تُرتب بأماكن البيانات نفسها
  final slots = [...data];
  for (var i = 0; i < order.length; i++) {
    final from = order[i], to = slots[i];
    final row = old[from]!;
    for (final c in row.cells.values) {
      if (c.formula != null) c.formula = shiftFormula(c.formula!, to - from, 0);
    }
    s.rows[to] = row;
  }
  return data.length;
}

// ---------------- الاستخراج والتقسيم ----------------

enum CondOp { contains, equals, notEquals, greater, less, empty, notEmpty }

class RowCond {
  const RowCond(this.col, this.op, [this.value = '']);
  final int col;
  final CondOp op;
  final String value;

  bool test(XCell? c) {
    final t = c?.text ?? '';
    final n = c?.number ?? num.tryParse(t.trim());
    final v = num.tryParse(value.trim().replaceAllMapped(RegExp('[٠-٩]'), (m) => '${m[0]!.codeUnitAt(0) - 0x660}'));
    return switch (op) {
      CondOp.contains => normCell(t).contains(normCell(value)),
      CondOp.equals => normCell(t) == normCell(value) || (n != null && v != null && n == v),
      CondOp.notEquals => !(normCell(t) == normCell(value) || (n != null && v != null && n == v)),
      CondOp.greater => n != null && v != null && n > v,
      CondOp.less => n != null && v != null && n < v,
      CondOp.empty => t.trim().isEmpty,
      CondOp.notEmpty => t.trim().isNotEmpty,
    };
  }
}

/// يحذف من الحزمة كل الأوراق ما عدا [keep] (بالترتيب نفسه).
void keepOnlySheets(XlsxPkg pkg, Set<int> keep) {
  final wb = pkg.workbook.rootElement;
  final sheetsEl = wb.childElements.firstWhere((e) => e.localName == 'sheets');
  final rels = pkg.rels('xl/workbook.xml').rootElement;
  final removedNames = <String>{};
  final oldIndex = <int, int>{};
  var k = 0;
  for (var i = 0; i < pkg.sheets.length; i++) {
    final ref = pkg.sheets[i];
    if (keep.contains(i)) {
      oldIndex[i] = k++;
      continue;
    }
    removedNames.add(ref.name);
    sheetsEl.children.remove(ref.element);
    final rid = ref.element.attributes.where((a) => a.name.local == 'id').map((a) => a.value).firstOrNull;
    rels.children.removeWhere((r) => r is XmlElement && r.getAttribute('Id') == rid);
    pkg.parts.remove(ref.path);
    pkg.parts.remove(XlsxPkg.relsOf(ref.path));
    pkg.removeOverride(ref.path);
  }
  // الأسماء المعرّفة التي تخص الأوراق المحذوفة
  final dn = wb.childElements.where((e) => e.localName == 'definedNames').firstOrNull;
  if (dn != null) {
    for (final d in dn.childElements.toList()) {
      final local = int.tryParse(d.getAttribute('localSheetId') ?? '');
      final refersRemoved = removedNames.any((n) => d.innerText.contains('$n!') || d.innerText.contains("'$n'!"));
      if ((local != null && !keep.contains(local)) || refersRemoved) {
        dn.children.remove(d);
      } else if (local != null) {
        d.setAttribute('localSheetId', '${oldIndex[local]}');
      }
    }
    if (dn.childElements.isEmpty) wb.children.remove(dn);
  }
  for (final v in wb.descendants.whereType<XmlElement>().where((e) => e.localName == 'workbookView')) {
    v.removeAttribute('activeTab');
    v.removeAttribute('firstSheet');
  }
  // ورقة ظاهرة واحدة على الأقل
  final left = sheetsEl.childElements.toList();
  if (left.isNotEmpty && left.every((e) => (e.getAttribute('state') ?? 'visible') != 'visible')) left.first.removeAttribute('state');
  for (final sv in [for (final i in keep) pkg.xml(pkg.sheets[i].path)].whereType<XmlDocument>()) {
    for (final e in sv.descendants.whereType<XmlElement>().where((e) => e.localName == 'sheetView')) {
      e.removeAttribute('tabSelected');
    }
  }
  pkg.invalidateCalc();
}

/// يحوّل المعادلات إلى قيمها (للبيانات المستخرجة التي لم تعد مراجعها موجودة).
/// يرجع عدد المعادلات المحوّلة.
int formulasToValues(XSheet s) {
  var n = 0;
  for (final r in s.rows.values) {
    for (final c in r.cells.values) {
      if (c.formula != null) n++;
      c.formula = null;
    }
  }
  return n;
}

/// ملف جديد فيه العناوين والصفوف المطابقة للشروط فقط، والأعمدة [columns] (null = كلها)، بتنسيقها.
(Uint8List, int) extractRows(Uint8List bytes, int sheet, List<RowCond> conds, {bool all = true, List<int>? columns}) {
  final pkg = XlsxPkg(ensureXlsx(bytes));
  final s = pkg.sheet(sheet);
  final h = headerRow(s);
  formulasToValues(s);
  final drop = <int>{};
  var kept = 0;
  // صف الإجمالي وما بعد الجدول لا يدخلان بالاستخراج
  final data = dataRows(s).toSet();
  for (final r in s.rows.keys) {
    if (r <= h) continue;
    final ok = data.contains(r) && (conds.isEmpty || (all ? conds.every((c) => c.test(s.cell(r, c.col))) : conds.any((c) => c.test(s.cell(r, c.col)))));
    if (ok && s.rows[r]!.cells.values.any((c) => !c.isBlank)) {
      kept++;
    } else {
      drop.add(r);
    }
  }
  deleteRows(s, drop);
  if (columns != null) deleteCols(s, {for (var c = 0; c <= s.maxCol; c++) if (!columns.contains(c)) c});
  refreshCachedValues(s);
  s.write();
  keepOnlySheets(pkg, {sheet});
  return (pkg.save(), kept);
}

/// كل ورقة في ملف مستقل بتنسيقها كاملاً.
List<(String, Uint8List)> splitSheets(Uint8List bytes) {
  final src = ensureXlsx(bytes);
  final n = XlsxPkg(src).sheets.length;
  return [
    for (var i = 0; i < n; i++)
      () {
        final pkg = XlsxPkg(src);
        final name = pkg.sheets[i].name;
        keepOnlySheets(pkg, {i});
        return (name, pkg.save());
      }(),
  ];
}

/// ورقة لكل قيمة مختلفة في العمود [col] (مثلاً لكل قسم)، بالعناوين والتنسيق نفسه. ملف واحد.
Uint8List splitByColumn(Uint8List bytes, int sheet, int col) {
  final src = ensureXlsx(bytes);
  final probe = XlsxPkg(src).sheet(sheet);
  final h = headerRow(probe);
  final groups = <String, List<int>>{};
  final label = <String, String>{};
  for (final r in dataRows(probe)) {
    if (probe.rows[r]!.cells.values.every((c) => c.isBlank)) continue;
    final t = probe.text(r, col).trim();
    final k = normCell(t);
    (groups[k] ??= []).add(r);
    label[k] ??= t.isEmpty ? 'فارغ' : t;
  }
  if (groups.length > 150) throw const FormatException('العمود فيه أكثر من 150 قيمة مختلفة: اختر عموداً آخر');
  if (groups.isEmpty) throw const FormatException('لا توجد بيانات تحت العناوين');
  final pkg = XlsxPkg(src);
  final base = pkg.sheets[sheet];
  final sheetsEl = pkg.workbook.rootElement.childElements.firstWhere((e) => e.localName == 'sheets');
  var maxId = 0;
  for (final e in sheetsEl.childElements) {
    final v = int.tryParse(e.getAttribute('sheetId') ?? '') ?? 0;
    if (v > maxId) maxId = v;
  }
  final used = <String>{for (final s in pkg.sheets) s.name.toLowerCase()};
  for (final g in groups.entries) {
    final path = pkg.freeName('xl/worksheets', 'sheet', 'xml');
    final doc = pkg.xml(base.path)!.copy();
    // ما يشير لأجزاء أخرى (رسوم، جداول، تعليقات، روابط) لا يُنسخ
    _stripForeign(doc);
    pkg.setXml(path, doc);
    pkg.ensureOverride(path, XlsxPkg.ctSheet);
    final rid = pkg.addRel('xl/workbook.xml', XlsxPkg.relSheet, path.substring('xl/'.length));
    var name = label[g.key]!.replaceAll(RegExp(r'[\\/?*\[\]:]'), ' ').trim();
    if (name.length > 28) name = name.substring(0, 28);
    var unique = name;
    for (var k = 2; used.contains(unique.toLowerCase()); k++) {
      unique = '$name $k';
    }
    used.add(unique.toLowerCase());
    final el = XmlElement(XmlName('sheet'), [
      XmlAttribute(XmlName('name'), unique),
      XmlAttribute(XmlName('sheetId'), '${++maxId}'),
      XmlAttribute(XmlName.fromString('r:id'), rid),
    ]);
    sheetsEl.children.add(el);
    pkg.sheets.add(XSheetRef(unique, path, el));
    final s = pkg.sheet(pkg.sheets.length - 1);
    final keepRows = g.value.toSet();
    formulasToValues(s);
    deleteRows(s, {for (final r in s.rows.keys) if (r > h && !keepRows.contains(r)) r});
    s.write();
  }
  final rootNs = pkg.workbook.rootElement;
  if (!rootNs.attributes.any((a) => a.name.qualified == 'xmlns:r')) rootNs.attributes.add(XmlAttribute(XmlName.fromString('xmlns:r'), XlsxPkg.nsR));
  final original = probe.pkg.sheets.length;
  keepOnlySheets(pkg, {for (var i = original; i < pkg.sheets.length; i++) i});
  return pkg.save();
}

void _stripForeign(XmlDocument doc, {bool conditional = false}) {
  for (final e in doc.rootElement.childElements.toList()) {
    if (const ['drawing', 'legacyDrawing', 'legacyDrawingHF', 'tableParts', 'hyperlinks', 'picture', 'oleObjects', 'controls', 'extLst'].contains(e.localName) ||
        e.name.prefix != null ||
        (conditional && e.localName == 'conditionalFormatting')) {
      doc.rootElement.children.remove(e);
    }
  }
  // مراجع لأجزاء لم تُنسخ (r:id في إعداد الطباعة) وخصائص ببادئات قد لا تكون معرّفة
  for (final e in [doc.rootElement, ...doc.rootElement.descendants.whereType<XmlElement>()]) {
    e.attributes.removeWhere((a) => a.name.prefix != null && a.name.prefix != 'xml' && a.name.prefix != 'xmlns');
  }
}

// ---------------- النص إلى أعمدة، الدمج ----------------

/// يقسم نص العمود [col] بالفاصل إلى أعمدة جديدة في آخر الجدول. يرجع عدد الأعمدة الجديدة.
int textToColumns(XSheet s, int col, String sep) {
  final h = headerRow(s);
  final start = s.maxCol + 1;
  var width = 0;
  final pat = sep == ' ' ? RegExp(r'\s+') : RegExp(RegExp.escape(sep));
  for (final r in s.rows.keys.toList()..sort()) {
    if (r <= h) continue;
    final c = s.cell(r, col);
    if (c == null || c.isBlank) continue;
    final parts = c.text.split(pat).map((x) => x.trim()).toList();
    if (parts.length < 2) continue;
    for (var i = 0; i < parts.length; i++) {
      final n = num.tryParse(parts[i]);
      final isNum = n != null && RegExp(r'^-?\d+(\.\d+)?$').hasMatch(parts[i]) && (parts[i] == '0' || !parts[i].startsWith('0') || parts[i].startsWith('0.')) && parts[i].replaceAll(RegExp(r'[-.]'), '').length <= 11;
      s.set(r, start + i, isNum ? XCell(XKind.num, parts[i], style: c.style) : XCell.ofText(parts[i], style: c.style));
    }
    if (parts.length > width) width = parts.length;
  }
  final head = s.cell(h, col);
  for (var i = 0; i < width; i++) {
    s.set(h, start + i, XCell.ofText('${head?.text.trim().isNotEmpty == true ? head!.text.trim() : colLetters(col)} ${i + 1}', style: head?.style));
  }
  return width;
}

/// دمج نطاق (A1:D1): تبقى قيمة الخلية الأولى، وتُفرغ البقية.
void mergeRange(XSheet s, String ref) {
  final r = parseRange(ref);
  if (r == null || (r.$1 == r.$3 && r.$2 == r.$4)) throw const FormatException('اكتب نطاقاً مثل A1:D1');
  for (final m in s.merges) {
    final o = parseRange(m);
    if (o != null && !(o.$3 < r.$1 || o.$1 > r.$3 || o.$4 < r.$2 || o.$2 > r.$4)) throw FormatException('النطاق يتداخل مع دمج موجود ($m)');
  }
  for (var y = r.$1; y <= r.$3; y++) {
    for (var x = r.$2; x <= r.$4; x++) {
      if (y == r.$1 && x == r.$2) continue;
      final c = s.cell(y, x);
      if (c != null) s.set(y, x, XCell(XKind.empty, '', style: c.style));
    }
  }
  s.setMerges([...s.merges, rangeRef(r.$1, r.$2, r.$3, r.$4)]);
}

/// فك كل الدمج في الورقة. [fill] = تُكتب قيمة الخلية الأولى في كل خلايا النطاق.
int unmergeAll(XSheet s, {bool fill = false}) {
  final ms = s.merges;
  if (fill) {
    for (final m in ms) {
      final r = parseRange(m);
      if (r == null) continue;
      final top = s.cell(r.$1, r.$2);
      if (top == null) continue;
      for (var y = r.$1; y <= r.$3; y++) {
        for (var x = r.$2; x <= r.$4; x++) {
          if (y == r.$1 && x == r.$2) continue;
          final st = s.cell(y, x)?.style ?? top.style;
          s.set(y, x, XCell(top.kind, top.text, style: st));
        }
      }
    }
  }
  s.setMerges(const []);
  return ms.length;
}

/// يدمج الخلايا المتجاورة المتساوية في العمود [col] (تحت العناوين). يرجع عدد النطاقات.
int mergeEqualRuns(XSheet s, int col) {
  final h = headerRow(s);
  final dr = dataRows(s);
  final mr = dr.isEmpty ? h : dr.last;
  final out = <String>[];
  var start = h + 1;
  for (var r = h + 1; r <= mr + 1; r++) {
    final same = r <= mr && normCell(s.text(r, col)).isNotEmpty && normCell(s.text(r, col)) == normCell(s.text(start, col));
    if (!same) {
      if (r - 1 > start && normCell(s.text(start, col)).isNotEmpty) out.add(rangeRef(start, col, r - 1, col));
      start = r;
    }
  }
  final existing = s.merges;
  for (final m in out) {
    final r = parseRange(m)!;
    if (existing.any((e) {
      final o = parseRange(e);
      return o != null && !(o.$3 < r.$1 || o.$1 > r.$3 || o.$4 < r.$2 || o.$2 > r.$4);
    })) {
      continue;
    }
    for (var y = r.$1 + 1; y <= r.$3; y++) {
      final c = s.cell(y, col);
      if (c != null) s.set(y, col, XCell(XKind.empty, '', style: c.style));
    }
    existing.add(m);
  }
  s.setMerges(existing);
  return out.length;
}

// ---------------- المعادلات التلقائية ----------------

enum AggFn { sum, average, count, min, max }

extension AggText on AggFn {
  String get fn => const {AggFn.sum: 'SUM', AggFn.average: 'AVERAGE', AggFn.count: 'COUNT', AggFn.min: 'MIN', AggFn.max: 'MAX'}[this]!;
  String get label => const {AggFn.sum: 'المجموع', AggFn.average: 'المعدل', AggFn.count: 'العدد', AggFn.min: 'الأصغر', AggFn.max: 'الأكبر'}[this]!;
}

/// الأعمدة الرقمية: 60٪ على الأقل من خلايا البيانات أرقام.
List<int> numericColumns(XSheet s) {
  final data = dataRows(s);
  final out = <int>[];
  for (var c = 0; c <= s.maxCol; c++) {
    var nums = 0, filled = 0;
    for (final r in data) {
      final x = s.cell(r, c);
      if (x == null || x.isBlank) continue;
      filled++;
      if (x.number != null) nums++;
    }
    if (filled > 0 && nums >= filled * 0.6) out.add(c);
  }
  return out;
}

num _agg(AggFn f, List<num> v) => switch (f) {
      AggFn.sum => v.fold<num>(0, (a, b) => a + b),
      AggFn.average => v.isEmpty ? 0 : v.fold<num>(0, (a, b) => a + b) / v.length,
      AggFn.count => v.length,
      AggFn.min => v.isEmpty ? 0 : v.reduce((a, b) => a < b ? a : b),
      AggFn.max => v.isEmpty ? 0 : v.reduce((a, b) => a > b ? a : b),
    };

/// صف إجمالي أسفل الجدول و/أو عمود إجمالي لكل صف، بمعادلات حقيقية وقيمها محسوبة.
int addTotals(XSheet s, AggFn f, {bool row = true, bool column = false}) {
  final h = headerRow(s);
  final nums = numericColumns(s);
  if (nums.isEmpty) throw const FormatException('لا توجد أعمدة أرقام في الجدول');
  final data = [for (final r in dataRows(s)) if (s.rows[r]!.cells.values.any((c) => !c.isBlank)) r];
  if (data.isEmpty) throw const FormatException('لا توجد بيانات تحت العناوين');
  if (row && s.rows.keys.any((r) => r > data.last && isTotalRow(s, r))) throw const FormatException('في الجدول صف إجمالي مسبقاً');
  final st = XStyles(s.pkg);
  var added = 0;
  if (column) {
    final c = s.maxCol + 1;
    final head = s.cell(h, nums.first);
    s.set(h, c, XCell.ofText(f.label, style: head?.style));
    for (final r in data) {
      final vals = [for (final k in nums) s.cell(r, k)?.number].whereType<num>().toList();
      final contiguous = nums.last - nums.first + 1 == nums.length;
      final args = contiguous ? rangeRef(r, nums.first, r, nums.last) : nums.map((k) => a1(r, k)).join(',');
      s.set(r, c, XCell(XKind.num, XCell.ofNum(_agg(f, vals)).text, formula: '${f.fn}($args)', style: s.cell(r, nums.last)?.style));
      added++;
    }
    nums.add(c);
  }
  if (row) {
    final r = data.last + 1;
    if (s.rows[r] != null && s.rows[r]!.cells.values.any((c) => !c.isBlank)) throw const FormatException('الصف تحت الجدول غير فارغ');
    final labelCol = List.generate(s.maxCol + 1, (i) => i).firstWhere((c) => !nums.contains(c), orElse: () => -1);
    if (labelCol >= 0) s.set(r, labelCol, XCell.ofText(f.label, style: st.derive(s.cell(data.last, labelCol)?.style ?? 0, bold: true)));
    for (final c in nums) {
      final vals = [for (final x in data) s.cell(x, c)?.number].whereType<num>().toList();
      s.set(r, c, XCell(XKind.num, XCell.ofNum(_agg(f, vals)).text, formula: '${f.fn}(${rangeRef(data.first, c, data.last, c)})', style: st.derive(s.cell(data.last, c)?.style ?? 0, bold: true)));
      added++;
    }
  }
  return added;
}

// ---------------- التنسيق ----------------

/// تنسيق الجدول: عناوين عريضة بخلفية، حدود لكل الخلايا، عرض أعمدة مناسب، تثبيت صف العناوين، وزر تصفية.
int formatTable(XSheet s, {int headerFill = 0xFFD9E2F3, bool borders = true, bool autoWidth = true, bool freeze = true, bool filter = true}) {
  final h = headerRow(s);
  final mr = s.maxRow, mc = s.maxCol;
  if (mc < 0) return 0;
  final st = XStyles(s.pkg);
  var n = 0;
  for (var r = h; r <= mr; r++) {
    for (var c = 0; c <= mc; c++) {
      final x = s.cell(r, c);
      final base = x?.style ?? 0;
      final ns = r == h ? st.derive(base, bold: true, fillRgb: headerFill, borders: borders ? true : null, center: true) : (borders ? st.derive(base, borders: true) : base);
      if (x == null) {
        if (!borders) continue;
        s.set(r, c, XCell(XKind.empty, '', style: ns));
      } else {
        x.style = ns;
      }
      n++;
    }
  }
  final root = s.doc.rootElement;
  if (autoWidth) {
    s.removeElement('cols');
    final cols = s.element('cols');
    for (var c = 0; c <= mc; c++) {
      var w = 6;
      for (var r = h; r <= mr; r++) {
        final t = s.text(r, c);
        final len = t.split('\n').fold<int>(0, (m, l) => l.length > m ? l.length : m);
        if (len > w) w = len;
      }
      cols.children.add(XmlElement(XmlName('col'), [
        XmlAttribute(XmlName('min'), '${c + 1}'),
        XmlAttribute(XmlName('max'), '${c + 1}'),
        XmlAttribute(XmlName('width'), '${(w.clamp(6, 60) * 1.2 + 2).toStringAsFixed(1)}'),
        XmlAttribute(XmlName('customWidth'), '1'),
      ]));
    }
  }
  if (freeze) {
    final views = s.element('sheetViews');
    if (views.childElements.isEmpty) views.children.add(XmlElement(XmlName('sheetView'), [XmlAttribute(XmlName('workbookViewId'), '0')]));
    final v = views.childElements.first;
    v.children.removeWhere((c) => c is XmlElement && (c.localName == 'pane' || c.localName == 'selection'));
    v.children.insert(0, XmlElement(XmlName('pane'), [
      XmlAttribute(XmlName('ySplit'), '${h + 1}'),
      XmlAttribute(XmlName('topLeftCell'), a1(h + 1, 0)),
      XmlAttribute(XmlName('activePane'), 'bottomLeft'),
      XmlAttribute(XmlName('state'), 'frozen'),
    ]));
    v.children.insert(1, XmlElement(XmlName('selection'), [XmlAttribute(XmlName('pane'), 'bottomLeft')]));
  }
  if (filter && mr > h) {
    s.removeElement('autoFilter');
    s.element('autoFilter').setAttribute('ref', rangeRef(h, 0, mr, mc));
  }
  if (root.childElements.where((e) => e.localName == 'sheetFormatPr').isEmpty) s.element('sheetFormatPr').setAttribute('defaultRowHeight', '15');
  return n;
}

// ---------------- دمج الأوراق والملفات ----------------

List<String> _headers(XSheet s) {
  final h = headerRow(s);
  return [for (var c = 0; c <= s.maxCol; c++) s.text(h, c)];
}

/// ورقة جديدة في الملف [target] تجمع صفوف عدة أوراق (من نفس الملف أو ملفات أخرى) تحت بعضها، والأعمدة تُطابق باسم العنوان.
/// [sourceCol] = عمود إضافي فيه اسم الورقة أو الملف.
int _stackInto(XlsxPkg target, List<(XlsxPkg, int, String)> sources, String name, {bool sourceCol = true}) {
  final first = target.sheet(0);
  final st = XStyles(target);
  final heads = <String>[];
  final headKey = <String>[];
  final headStyle = <int, int?>{};
  final rows = <Map<int, (XCell, int?)>>[];
  final origin = <String>[];
  for (final (pkg, i, label) in sources) {
    final s = pkg.sheet(i);
    final srcSt = identical(pkg, target) ? null : XStyles(pkg);
    final h = headerRow(s);
    final hs = _headers(s);
    final map = <int, int>{};
    for (var c = 0; c < hs.length; c++) {
      if (hs[c].trim().isEmpty) continue;
      final k = normCell(hs[c]);
      var j = headKey.indexOf(k);
      if (j < 0) {
        heads.add(hs[c].trim());
        headKey.add(k);
        j = heads.length - 1;
        final hst = s.cell(h, c)?.style;
        headStyle[j] = hst == null ? null : (srcSt == null ? hst : st.import(srcSt, hst));
      }
      map[c] = j;
    }
    for (final r in dataRows(s)) {
      if (s.rows[r]!.cells.values.every((c) => c.isBlank)) continue;
      final line = <int, (XCell, int?)>{};
      for (final e in map.entries) {
        final c = s.cell(r, e.key);
        if (c == null) continue;
        final x = c.copy()..formula = null;
        final style = x.style == null ? null : (srcSt == null ? x.style : st.import(srcSt, x.style!));
        line[e.value] = (x, style);
      }
      rows.add(line);
      origin.add(label);
    }
  }
  // ورقة جديدة مبنية على نسخة من الأولى (لإعدادات العرض)
  final path = target.freeName('xl/worksheets', 'sheet', 'xml');
  final doc = XmlDocument.parse('<?xml version="1.0" encoding="UTF-8" standalone="yes"?><worksheet xmlns="${XlsxPkg.ns}" xmlns:r="${XlsxPkg.nsR}">'
      '<sheetViews><sheetView workbookViewId="0"${(first.doc.toXmlString().contains('rightToLeft="1"')) ? ' rightToLeft="1"' : ''}/></sheetViews><sheetData/></worksheet>');
  target.setXml(path, doc);
  target.ensureOverride(path, XlsxPkg.ctSheet);
  final rid = target.addRel('xl/workbook.xml', XlsxPkg.relSheet, path.substring('xl/'.length));
  final sheetsEl = target.workbook.rootElement.childElements.firstWhere((e) => e.localName == 'sheets');
  var maxId = 0;
  for (final e in sheetsEl.childElements) {
    final v = int.tryParse(e.getAttribute('sheetId') ?? '') ?? 0;
    if (v > maxId) maxId = v;
  }
  var unique = name;
  for (var k = 2; target.sheets.any((s) => s.name == unique); k++) {
    unique = '$name $k';
  }
  final el = XmlElement(XmlName('sheet'), [XmlAttribute(XmlName('name'), unique), XmlAttribute(XmlName('sheetId'), '${maxId + 1}'), XmlAttribute(XmlName.fromString('r:id'), rid)]);
  sheetsEl.children.add(el);
  final root = target.workbook.rootElement;
  if (!root.attributes.any((a) => a.name.qualified == 'xmlns:r')) root.attributes.add(XmlAttribute(XmlName.fromString('xmlns:r'), XlsxPkg.nsR));
  target.sheets.add(XSheetRef(unique, path, el));
  final out = target.sheet(target.sheets.length - 1);
  final off = sourceCol ? 1 : 0;
  final boldHead = st.derive(0, bold: true);
  if (sourceCol) out.set(0, 0, XCell.ofText('المصدر', style: headStyle.values.whereType<int>().firstOrNull ?? boldHead));
  for (var j = 0; j < heads.length; j++) {
    out.set(0, j + off, XCell.ofText(heads[j], style: headStyle[j] ?? boldHead));
  }
  for (var i = 0; i < rows.length; i++) {
    if (sourceCol) out.set(i + 1, 0, XCell.ofText(origin[i]));
    for (var j = 0; j < heads.length; j++) {
      final cell = rows[i][j];
      if (cell == null) continue;
      final (c, style) = cell;
      c.style = style;
      out.set(i + 1, j + off, c);
    }
  }
  refreshCachedValues(out);
  out.write();
  return rows.length;
}

/// يجمع أوراق [sheets] من الملف نفسه في ورقة جديدة «الدمج». يرجع الملف وعدد الصفوف.
(Uint8List, int) stackSheets(Uint8List bytes, List<int> sheets, {bool sourceCol = true}) {
  final pkg = XlsxPkg(ensureXlsx(bytes));
  final n = _stackInto(pkg, [for (final i in sheets) (pkg, i, pkg.sheets[i].name)], 'الدمج', sourceCol: sourceCol);
  pkg.invalidateCalc();
  return (pkg.save(), n);
}

/// دمج ملفات: [stack] = كل الصفوف في ورقة واحدة حسب العناوين، وإلا كل ورقة من كل ملف تُنقل بتنسيقها إلى ملف واحد.
(Uint8List, int) mergeWorkbooks(List<(String, Uint8List)> files, {bool stack = false, bool sourceCol = true}) {
  if (files.length < 2) throw const FormatException('اختر ملفين أو أكثر للدمج');
  final base = XlsxPkg(ensureXlsx(files.first.$2));
  final others = [for (final f in files.skip(1)) (f.$1, XlsxPkg(ensureXlsx(f.$2)))];
  if (stack) {
    final n = _stackInto(base, [
      for (var i = 0; i < base.sheets.length; i++) (base, i, '${files.first.$1} - ${base.sheets[i].name}'),
      for (final (name, p) in others)
        for (var i = 0; i < p.sheets.length; i++) (p, i, '$name - ${p.sheets[i].name}'),
    ], 'الدمج', sourceCol: sourceCol);
    keepOnlySheets(base, {base.sheets.length - 1});
    return (base.save(), n);
  }
  var count = base.sheets.length;
  final st = XStyles(base);
  for (final (name, p) in others) {
    final srcSt = XStyles(p);
    for (var i = 0; i < p.sheets.length; i++) {
      final s = p.sheet(i);
      final path = base.freeName('xl/worksheets', 'sheet', 'xml');
      final doc = p.xml(p.sheets[i].path)!.copy();
      // التنسيق الشرطي يشير لتنسيقات الملف المصدر: لا يُنسخ
      _stripForeign(doc, conditional: true);
      // عرض الأعمدة بتنسيق عمود من الملف المصدر
      for (final c in doc.rootElement.descendants.whereType<XmlElement>().where((e) => e.localName == 'col')) {
        final v = c.getAttribute('style');
        if (v != null) c.setAttribute('style', '${st.import(srcSt, int.tryParse(v) ?? 0)}');
      }
      base.setXml(path, doc);
      base.ensureOverride(path, XlsxPkg.ctSheet);
      final rid = base.addRel('xl/workbook.xml', XlsxPkg.relSheet, path.substring('xl/'.length));
      final sheetsEl = base.workbook.rootElement.childElements.firstWhere((e) => e.localName == 'sheets');
      var maxId = 0;
      for (final e in sheetsEl.childElements) {
        final v = int.tryParse(e.getAttribute('sheetId') ?? '') ?? 0;
        if (v > maxId) maxId = v;
      }
      var nm = p.sheets.length == 1 ? name : '$name - ${p.sheets[i].name}';
      nm = nm.replaceAll(RegExp(r'[\\/?*\[\]:]'), ' ').trim();
      if (nm.length > 28) nm = nm.substring(0, 28);
      var unique = nm;
      for (var k = 2; base.sheets.any((x) => x.name.toLowerCase() == unique.toLowerCase()); k++) {
        unique = '$nm $k';
      }
      final el = XmlElement(XmlName('sheet'), [XmlAttribute(XmlName('name'), unique), XmlAttribute(XmlName('sheetId'), '${maxId + 1}'), XmlAttribute(XmlName.fromString('r:id'), rid)]);
      sheetsEl.children.add(el);
      base.sheets.add(XSheetRef(unique, path, el));
      final out = XSheet(base, base.sheets.length - 1, doc, {
        for (final e in s.rows.entries)
          e.key: XRow([for (final a in e.value.attrs) if (a.name.prefix == null) a.copy()], {
            for (final c in e.value.cells.entries) c.key: c.value.copy()..style = c.value.style == null ? null : st.import(srcSt, c.value.style!),
          }),
      });
      // الصفوف بتنسيق صف كامل (s) تشير لتنسيقات الملف المصدر
      for (final r in out.rows.values) {
        for (final a in r.attrs) {
          if (a.name.local == 's') a.value = '${st.import(srcSt, int.tryParse(a.value) ?? 0)}';
        }
      }
      out.write();
      count++;
    }
  }
  final root = base.workbook.rootElement;
  if (!root.attributes.any((a) => a.name.qualified == 'xmlns:r')) root.attributes.add(XmlAttribute(XmlName.fromString('xmlns:r'), XlsxPkg.nsR));
  base.invalidateCalc();
  return (base.save(), count);
}

// ---------------- القيم المحسوبة ----------------

/// يعيد حساب القيمة المحفوظة لكل معادلة بسيطة في الورقة (+ - * / وأقواس، وSUM/AVERAGE/COUNT/MIN/MAX على نطاقات
/// من نفس الورقة)، حتى يرى أي برنامج لا يعيد الحساب (والبرنامج نفسه) القيم الصحيحة بعد الحذف والفرز.
/// المعادلات الأخرى تبقى قيمتها كما هي ويعيد إكسل حسابها عند الفتح. يرجع عدد ما تغيّر.
int refreshCachedValues(XSheet s) {
  final cells = <(int, int, XCell)>[
    for (final r in s.rows.entries)
      for (final c in r.value.cells.entries)
        if (c.value.formula != null) (r.key, c.key, c.value),
  ];
  if (cells.isEmpty) return 0;
  var changed = 0;
  // مرات قليلة حتى تستقر المعادلات المعتمدة على معادلات
  for (var pass = 0; pass < 4; pass++) {
    var any = false;
    for (final (_, _, x) in cells) {
      final v = _SimpleEval(s, x.formula!).run();
      if (v == null || v.isNaN || v.isInfinite) continue;
      final t = numText(v);
      if (x.kind != XKind.num || x.text != t) {
        x
          ..kind = XKind.num
          ..text = t;
        changed++;
        any = true;
      }
    }
    if (!any) break;
  }
  return changed;
}

class _SimpleEval {
  _SimpleEval(this.s, String f) : src = f.replaceAll(' ', '');
  final XSheet s;
  final String src;
  int i = 0;

  num? run() {
    try {
      final v = _expr();
      return i == src.length ? v : null;
    } on FormatException {
      return null;
    }
  }

  Never _fail() => throw const FormatException('');

  num _expr() {
    var v = _term();
    while (i < src.length && (src[i] == '+' || src[i] == '-')) {
      final op = src[i++];
      final b = _term();
      v = op == '+' ? v + b : v - b;
    }
    return v;
  }

  num _term() {
    var v = _factor();
    while (i < src.length && (src[i] == '*' || src[i] == '/')) {
      final op = src[i++];
      final b = _factor();
      if (op == '/' && b == 0) _fail();
      v = op == '*' ? v * b : v / b;
    }
    return v;
  }

  static final _num = RegExp(r'\d+(\.\d+)?');
  static final _fn = RegExp(r'(SUM|AVERAGE|COUNT|MIN|MAX)\(');
  static final _ref = RegExp(r'\$?[A-Z]{1,3}\$?\d+(:\$?[A-Z]{1,3}\$?\d+)?');

  num _factor() {
    if (i >= src.length) _fail();
    if (src[i] == '-') {
      i++;
      return -_factor();
    }
    if (src[i] == '(') {
      i++;
      final v = _expr();
      if (i >= src.length || src[i] != ')') _fail();
      i++;
      return v;
    }
    final fm = _fn.matchAsPrefix(src, i);
    if (fm != null) {
      i = fm.end;
      final vals = <num>[];
      while (true) {
        final rm = _ref.matchAsPrefix(src, i);
        if (rm == null) _fail();
        i = rm.end;
        vals.addAll(_values(rm[0]!.replaceAll(r'$', '')));
        if (i < src.length && src[i] == ',') {
          i++;
          continue;
        }
        break;
      }
      if (i >= src.length || src[i] != ')') _fail();
      i++;
      final f = AggFn.values.firstWhere((x) => x.fn == fm[1]);
      // متوسط بلا أرقام خطأ في إكسل
      if (vals.isEmpty && f == AggFn.average) _fail();
      return _agg(f, vals);
    }
    final nm = _num.matchAsPrefix(src, i);
    if (nm != null) {
      i = nm.end;
      return num.parse(nm[0]!);
    }
    final rm = _ref.matchAsPrefix(src, i);
    if (rm != null && !rm[0]!.contains(':')) {
      i = rm.end;
      // مرجع يتبعه ! أو ( ليس مرجع خلية بسيط
      if (i < src.length && (src[i] == '!' || src[i] == '(')) _fail();
      final p = parseA1(rm[0]!.replaceAll(r'$', ''));
      if (p == null) _fail();
      final x = s.cell(p.$1, p.$2);
      if (x == null || x.isBlank) return 0;
      final n = x.number;
      if (n == null) _fail();
      return n;
    }
    _fail();
  }

  List<num> _values(String ref) {
    final r = parseRange(ref.contains(':') ? ref : '$ref:$ref');
    if (r == null) _fail();
    return [
      for (var y = r.$1; y <= r.$3; y++)
        for (var x = r.$2; x <= r.$4; x++)
          if (s.cell(y, x)?.number case final n?) n,
    ];
  }
}

/// بعد تعديل قيم خلايا (المحرر، تعديل للمقارنة): يحدّث القيم المحفوظة للمعادلات البسيطة التي تعتمد عليها،
/// مباشرة داخل XML الورقة بدون إعادة كتابتها (يبقى كل شيء آخر كما هو). يرجع الملف كما هو إذا لا شيء تغيّر.
Uint8List refreshWorkbookValues(Uint8List bytes) {
  final pkg = XlsxPkg(bytes);
  var any = false;
  for (var i = 0; i < pkg.sheets.length; i++) {
    final s = pkg.sheet(i);
    final before = <(int, int), String>{
      for (final r in s.rows.entries)
        for (final c in r.value.cells.entries)
          if (c.value.formula != null) (r.key, c.key): c.value.text,
    };
    if (before.isEmpty || refreshCachedValues(s) == 0) continue;
    final els = <String, XmlElement>{
      for (final e in s.doc.rootElement.descendants.whereType<XmlElement>())
        if (e.localName == 'c' && e.getAttribute('r') != null) e.getAttribute('r')!: e,
    };
    for (final k in before.keys) {
      final x = s.cell(k.$1, k.$2)!;
      if (x.text == before[k]) continue;
      final e = els[a1(k.$1, k.$2)];
      if (e == null) continue;
      e.removeAttribute('t');
      final v = e.childElements.where((c) => c.localName == 'v').firstOrNull;
      if (v != null) {
        v.innerText = x.text;
      } else {
        e.children.add(XmlElement(XmlName.fromString(e.name.prefix == null ? 'v' : '${e.name.prefix}:v'), const [], [XmlText(x.text)]));
      }
      any = true;
    }
  }
  if (!any) return bytes;
  pkg.invalidateCalc();
  return pkg.save();
}
