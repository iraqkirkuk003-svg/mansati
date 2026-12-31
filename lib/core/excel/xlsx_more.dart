import 'dart:math' as math;

import 'package:xml/xml.dart';

import 'excel_ops.dart' show keepOnlySheets, normCell;
import 'formula_engine.dart' show textToNumber;
import 'formula_refs.dart';
import 'xlsx_edit.dart';
import 'xlsx_pkg.dart';
import 'xlsx_styles.dart';

/// أوامر إكسل الإضافية للمحرر: الأوراق (إضافة، تسمية، نسخ، حذف، ترتيب، لون)، تجميد الألواح، الأبعاد والإخفاء،
/// إعداد الصفحة، التنسيق الشرطي، التحقق من البيانات، الارتباطات، التعليقات، الحماية، والعرض.
/// كلها تكتب عناصر إكسل الأصلية في مكانها الصحيح، فيفتحها إكسل وLibreOffice بنفس النتيجة.

XmlElement _el(String n, [Map<String, String> a = const {}, List<XmlNode> kids = const []]) =>
    XmlElement(XmlName(n), [for (final e in a.entries) XmlAttribute(XmlName(e.key), e.value)], kids);

XmlElement? _kid(XmlElement? e, String n) => e?.childElements.where((c) => c.localName == n).firstOrNull;

// ───────────────────────── الأوراق ─────────────────────────

/// سبب رفض اسم الورقة (قواعد إكسل)، أو null إذا مقبول.
String? sheetNameProblem(XlsxPkg pkg, String name, {int? self}) {
  final n = name.trim();
  if (n.isEmpty) return 'اكتب اسم الورقة';
  if (n.length > 31) return 'اسم الورقة 31 حرفاً على الأكثر';
  if (RegExp(r'[\\/?*\[\]:]').hasMatch(n)) return r'لا يجوز في الاسم: \ / ? * [ ] :';
  if (n.startsWith("'") || n.endsWith("'")) return "لا يبدأ الاسم أو ينتهي بـ '";
  for (var i = 0; i < pkg.sheets.length; i++) {
    if (i != self && pkg.sheets[i].name.toLowerCase() == n.toLowerCase()) return 'توجد ورقة بهذا الاسم';
  }
  return null;
}

String freeSheetName(XlsxPkg pkg, String base) {
  if (sheetNameProblem(pkg, base) == null) return base;
  for (var i = 2;; i++) {
    final tail = ' ($i)';
    final n = '${base.length > 31 - tail.length ? base.substring(0, 31 - tail.length) : base}$tail';
    if (sheetNameProblem(pkg, n) == null) return n;
  }
}

XmlElement _sheetsEl(XlsxPkg pkg) => pkg.workbook.rootElement.childElements.firstWhere((e) => e.localName == 'sheets');

int _insertSheet(XlsxPkg pkg, String name, XmlDocument doc, int at) {
  final path = pkg.freeName('xl/worksheets', 'sheet', 'xml');
  pkg.setXml(path, doc);
  pkg.ensureOverride(path, XlsxPkg.ctSheet);
  final rid = pkg.addRel('xl/workbook.xml', XlsxPkg.relSheet, path.substring(3));
  final root = pkg.workbook.rootElement;
  if (!root.attributes.any((a) => a.name.qualified == 'xmlns:r')) root.attributes.add(XmlAttribute(XmlName.fromString('xmlns:r'), XlsxPkg.nsR));
  final el = _sheetsEl(pkg);
  var id = 1;
  for (final s in el.childElements) {
    final v = int.tryParse(s.getAttribute('sheetId') ?? '') ?? 0;
    if (v >= id) id = v + 1;
  }
  final e = XmlElement(XmlName('sheet'), [XmlAttribute(XmlName('name'), name), XmlAttribute(XmlName('sheetId'), '$id'), XmlAttribute(XmlName.fromString('r:id'), rid)]);
  final kids = el.childElements.toList();
  if (at >= kids.length) {
    el.children.add(e);
  } else {
    el.children.insert(el.children.indexOf(kids[at]), e);
  }
  pkg.sheets.insert(at.clamp(0, pkg.sheets.length), XSheetRef(name, path, e));
  _shiftLocalNames(pkg, (i) => i >= at ? i + 1 : i);
  return at;
}

void _shiftLocalNames(XlsxPkg pkg, int? Function(int) map) {
  final dn = _kid(pkg.workbook.rootElement, 'definedNames');
  if (dn == null) return;
  for (final d in dn.childElements.toList()) {
    final l = int.tryParse(d.getAttribute('localSheetId') ?? '');
    if (l == null) continue;
    final n = map(l);
    if (n == null) {
      dn.children.remove(d);
    } else {
      d.setAttribute('localSheetId', '$n');
    }
  }
  if (dn.childElements.isEmpty) pkg.workbook.rootElement.children.remove(dn);
}

/// ورقة جديدة فارغة (من اليمين لليسار) بعد [after]. ترجع رقمها.
int addSheet(XlsxPkg pkg, String name, {int? after, bool rtl = true}) {
  final p = sheetNameProblem(pkg, name);
  if (p != null) throw FormatException(p);
  final doc = XmlDocument.parse('<?xml version="1.0" encoding="UTF-8" standalone="yes"?><worksheet xmlns="${XlsxPkg.ns}">'
      '<sheetViews><sheetView workbookViewId="0"${rtl ? ' rightToLeft="1"' : ''}/></sheetViews><sheetFormatPr defaultRowHeight="15"/><sheetData/></worksheet>');
  return _insertSheet(pkg, name.trim(), doc, after == null ? pkg.sheets.length : after + 1);
}

/// نسخة من الورقة [i] بعدها مباشرة (بلا رسوم وصور: تبقى في الأصل). اكتب الورقة المفتوحة قبلها ([XSheet.write]).
int duplicateSheet(XlsxPkg pkg, int i) {
  final doc = XmlDocument.parse(pkg.xml(pkg.sheets[i].path)!.toXmlString());
  final root = doc.rootElement;
  // ما يرتبط بملفات أخرى (رسم، تعليقات، جداول) لا يتكرر بمرجع واحد لورقتين
  root.children.removeWhere((c) => c is XmlElement && const {'drawing', 'legacyDrawing', 'legacyDrawingHF', 'tableParts', 'oleObjects', 'controls', 'picture', 'extLst'}.contains(c.localName));
  for (final h in root.descendants.whereType<XmlElement>().where((e) => e.localName == 'hyperlink').toList()) {
    if (h.attributes.any((a) => a.name.prefix != null && a.name.local == 'id')) h.parentElement!.children.remove(h);
  }
  final hl = _kid(root, 'hyperlinks');
  if (hl != null && hl.childElements.isEmpty) root.children.remove(hl);
  final ps = _kid(root, 'pageSetup');
  ps?.attributes.removeWhere((a) => a.name.prefix != null);
  for (final v in root.descendants.whereType<XmlElement>().where((e) => e.localName == 'sheetView')) {
    v.removeAttribute('tabSelected');
  }
  return _insertSheet(pkg, freeSheetName(pkg, pkg.sheets[i].name), doc, i + 1);
}

/// تغيير اسم الورقة، ومراجعها في معادلات كل الأوراق والأسماء المعرّفة والرسوم. الأوراق المفتوحة [live] تُعدَّل في الذاكرة.
void renameSheet(XlsxPkg pkg, int i, String name, {Map<int, XSheet> live = const {}}) {
  final p = sheetNameProblem(pkg, name, self: i);
  if (p != null) throw FormatException(p);
  final old = pkg.sheets[i], now = name.trim();
  if (old.name == now) return;
  String fix(String f) => renameInFormula(f, old.name, now);
  for (var k = 0; k < pkg.sheets.length; k++) {
    final s = live[k];
    if (s != null) {
      for (final r in s.rows.values) {
        for (final c in r.cells.values) {
          if (c.formula != null) c.formula = fix(c.formula!);
        }
      }
    }
    final d = pkg.xml(pkg.sheets[k].path);
    if (d == null) continue;
    for (final e in d.descendants.whereType<XmlElement>().where((e) => const {'f', 'formula', 'formula1', 'formula2'}.contains(e.localName)).toList()) {
      final t = e.innerText, n = fix(t);
      if (n != t) e.innerText = n;
    }
  }
  for (final d in pkg.workbook.descendants.whereType<XmlElement>().where((e) => e.localName == 'definedName').toList()) {
    d.innerText = fix(d.innerText);
  }
  for (final part in pkg.parts.keys.where((x) => x.startsWith('xl/charts/chart')).toList()) {
    for (final e in pkg.xml(part)!.descendants.whereType<XmlElement>().where((e) => e.localName == 'f').toList()) {
      e.innerText = fix(e.innerText);
    }
  }
  old.element.setAttribute('name', now);
  pkg.sheets[i] = XSheetRef(now, old.path, old.element);
}

/// يحذف الورقة. مراجعها في الأوراق الأخرى تصير ‎#REF! مثل إكسل. لا تُحذف آخر ورقة.
void deleteSheet(XlsxPkg pkg, int i) {
  if (pkg.sheets.length < 2) throw const FormatException('لا يمكن حذف الورقة الوحيدة في الملف');
  final name = pkg.sheets[i].name;
  keepOnlySheets(pkg, {for (var k = 0; k < pkg.sheets.length; k++) if (k != i) k});
  pkg.sheets.removeAt(i);
  for (final s in pkg.sheets) {
    for (final e in pkg.xml(s.path)!.descendants.whereType<XmlElement>().where((e) => const {'f', 'formula', 'formula1', 'formula2'}.contains(e.localName)).toList()) {
      final t = e.innerText, n = dropInFormula(t, name);
      if (n != t) e.innerText = n;
    }
  }
}

/// ينقل الورقة من مكان إلى مكان.
void moveSheet(XlsxPkg pkg, int from, int to) {
  if (from == to || to < 0 || to >= pkg.sheets.length) return;
  final el = _sheetsEl(pkg);
  final s = pkg.sheets.removeAt(from);
  pkg.sheets.insert(to, s);
  el.children.remove(s.element);
  final kids = el.childElements.toList();
  if (to >= kids.length) {
    el.children.add(s.element);
  } else {
    el.children.insert(el.children.indexOf(kids[to]), s.element);
  }
  int map(int i) => i == from ? to : (from < to ? (i > from && i <= to ? i - 1 : i) : (i >= to && i < from ? i + 1 : i));
  _shiftLocalNames(pkg, map);
  for (final v in pkg.workbook.descendants.whereType<XmlElement>().where((e) => e.localName == 'workbookView')) {
    v.removeAttribute('activeTab');
    v.removeAttribute('firstSheet');
  }
}

bool sheetHidden(XlsxPkg pkg, int i) => (pkg.sheets[i].element.getAttribute('state') ?? 'visible') != 'visible';

void setSheetHidden(XlsxPkg pkg, int i, bool hide) {
  if (hide && [for (var k = 0; k < pkg.sheets.length; k++) if (k != i && !sheetHidden(pkg, k)) k].isEmpty) throw const FormatException('يجب أن تبقى ورقة ظاهرة واحدة على الأقل');
  if (hide) {
    pkg.sheets[i].element.setAttribute('state', 'hidden');
  } else {
    pkg.sheets[i].element.removeAttribute('state');
  }
}

/// لون تبويب الورقة RRGGBB، أو null.
String? tabColor(XSheet s) {
  final v = _kid(_kid(s.doc.rootElement, 'sheetPr'), 'tabColor')?.getAttribute('rgb');
  return v == null || v.length < 6 ? null : v.substring(v.length - 6).toUpperCase();
}

void setTabColor(XSheet s, String? hex) {
  final pr = s.element('sheetPr');
  pr.children.removeWhere((c) => c is XmlElement && c.localName == 'tabColor');
  if (hex != null) pr.children.insert(0, _el('tabColor', {'rgb': 'FF$hex'}));
}

final _anySheet = RegExp(r"(?<![A-Za-z0-9_.\u0600-\u06FF'])(?:'((?:[^']|'')+)'|([A-Za-z_\u0600-\u06FF][A-Za-z0-9_.\u0600-\u06FF]*))!");

String _outsideText(String f, String Function(String) fn) {
  final out = StringBuffer();
  var i = 0;
  while (i < f.length) {
    final q = f.indexOf('"', i);
    if (q < 0) {
      out.write(fn(f.substring(i)));
      break;
    }
    out.write(fn(f.substring(i, q)));
    var k = q + 1;
    while (k < f.length) {
      if (f[k] == '"') {
        if (k + 1 < f.length && f[k + 1] == '"') {
          k += 2;
          continue;
        }
        break;
      }
      k++;
    }
    out.write(f.substring(q, k < f.length ? k + 1 : f.length));
    i = k + 1;
  }
  return '$out';
}

String sheetPrefix(String name) => RegExp(r'^[A-Za-z_\u0621-\u064A][A-Za-z0-9_\u0621-\u064A]*$').hasMatch(name) && parseA1(name) == null ? '$name!' : "'${name.replaceAll("'", "''")}'!";

String renameInFormula(String f, String old, String now) => !f.contains('!')
    ? f
    : _outsideText(
        f,
        (t) => t.replaceAllMapped(_anySheet, (m) {
              final n = m[1]?.replaceAll("''", "'") ?? m[2]!;
              return n.toLowerCase() == old.toLowerCase() ? sheetPrefix(now) : m[0]!;
            }));

String dropInFormula(String f, String name) => !f.contains('!')
    ? f
    : _outsideText(
        f,
        (t) => t.replaceAllMapped(RegExp('${_anySheet.pattern}(${r'\$?[A-Za-z]{1,3}\$?\d+(?::\$?[A-Za-z]{1,3}\$?\d+)?|\$?[A-Za-z]{1,3}:\$?[A-Za-z]{1,3}'})'), (m) {
              final n = m[1]?.replaceAll("''", "'") ?? m[2]!;
              return n.toLowerCase() == name.toLowerCase() ? '#REF!' : m[0]!;
            }));

// ───────────────────────── العرض ─────────────────────────

XmlElement _view(XSheet s) {
  final vs = s.element('sheetViews');
  var v = _kid(vs, 'sheetView');
  if (v == null) {
    v = _el('sheetView', {'workbookViewId': '0'});
    vs.children.add(v);
  }
  return v;
}

/// الصفوف والأعمدة المجمّدة (0، 0 = بلا تجميد).
(int, int) frozen(XSheet s) {
  final p = _kid(_kid(_kid(s.doc.rootElement, 'sheetViews'), 'sheetView'), 'pane');
  if (p == null || !(p.getAttribute('state') ?? '').startsWith('frozen')) return (0, 0);
  int n(String a) => double.tryParse(p.getAttribute(a) ?? '')?.toInt() ?? 0;
  return (n('ySplit'), n('xSplit'));
}

void freeze(XSheet s, int rows, int cols) {
  final v = _view(s);
  v.children.removeWhere((c) => c is XmlElement && (c.localName == 'pane' || c.localName == 'selection'));
  if (rows <= 0 && cols <= 0) return;
  final pane = rows > 0 && cols > 0 ? 'bottomRight' : (rows > 0 ? 'bottomLeft' : 'topRight');
  v.children.insert(
      0,
      _el('pane', {
        if (cols > 0) 'xSplit': '$cols',
        if (rows > 0) 'ySplit': '$rows',
        'topLeftCell': a1(rows, cols),
        'activePane': pane,
        'state': 'frozen',
      }));
  v.children.insert(1, _el('selection', {'pane': pane}));
}

bool sheetRtl(XSheet s) => _kid(_kid(s.doc.rootElement, 'sheetViews'), 'sheetView')?.getAttribute('rightToLeft') == '1';
void setSheetRtl(XSheet s, bool v) => v ? _view(s).setAttribute('rightToLeft', '1') : _view(s).removeAttribute('rightToLeft');
bool gridShown(XSheet s) => _kid(_kid(s.doc.rootElement, 'sheetViews'), 'sheetView')?.getAttribute('showGridLines') != '0';
void setGridShown(XSheet s, bool v) => v ? _view(s).removeAttribute('showGridLines') : _view(s).setAttribute('showGridLines', '0');

// ───────────────────────── الأبعاد والإخفاء ─────────────────────────

/// يغيّر خصائص الأعمدة [c1]..[c2] مع بقاء خصائص غيرها (عناصر col تُقسَّم عند الحدود).
void _editCols(XSheet s, int c1, int c2, void Function(XmlElement col) f) {
  final cols = s.element('cols');
  final old = [for (final c in cols.childElements) c.copy()];
  cols.children.clear();
  final a = c1 + 1, b = c2 + 1;
  var at = a;
  final out = <XmlElement>[];
  XmlElement piece(XmlElement? src, int from, int to) {
    final e = src?.copy() ?? _el('col');
    e
      ..setAttribute('min', '$from')
      ..setAttribute('max', '$to');
    return e;
  }

  for (final c in old) {
    final mn = int.parse(c.getAttribute('min')!), mx = int.parse(c.getAttribute('max')!);
    if (mx < a || mn > b) {
      if (mn > b && at <= b) {
        out.add(piece(null, at, b));
        f(out.last);
        at = b + 1;
      }
      out.add(c);
      continue;
    }
    if (mn < a) out.add(piece(c, mn, a - 1));
    final from = mn < a ? a : mn, to = mx > b ? b : mx;
    if (at < from) {
      out.add(piece(null, at, from - 1));
      f(out.last);
    }
    out.add(piece(c, from, to));
    f(out.last);
    at = to + 1;
    if (mx > b) out.add(piece(c, b + 1, mx));
  }
  if (at <= b) {
    out.add(piece(null, at, b));
    f(out.last);
  }
  out.sort((x, y) => int.parse(x.getAttribute('min')!) - int.parse(y.getAttribute('min')!));
  // عنصر العمود بلا عرض غير مقبول في إكسل
  for (final e in out) {
    if (e.getAttribute('width') == null) e.setAttribute('width', '9.140625');
  }
  cols.children.addAll(out);
}

/// عرض الأعمدة بعدد الحروف (0..255).
void setColWidth(XSheet s, int c1, int c2, double width) => _editCols(
    s,
    c1,
    c2,
    (e) => e
      ..setAttribute('width', '${width.clamp(0, 255)}')
      ..setAttribute('customWidth', '1'));

void setColsHidden(XSheet s, int c1, int c2, bool hide) => _editCols(s, c1, c2, (e) => hide ? e.setAttribute('hidden', '1') : e.removeAttribute('hidden'));

Set<int> hiddenCols(XSheet s) => {
      for (final c in _kid(s.doc.rootElement, 'cols')?.childElements ?? const <XmlElement>[])
        if (c.getAttribute('hidden') == '1' || c.getAttribute('hidden') == 'true')
          for (var i = math.max(1, int.tryParse(c.getAttribute('min') ?? '') ?? 1), to = int.tryParse(c.getAttribute('max') ?? '') ?? 0; i <= to && i <= 16384; i++) i - 1,
    };

/// ارتفاع الصفوف بالنقاط. null = تلقائي.
void setRowHeight(XSheet s, int r1, int r2, double? pt) {
  for (var r = r1; r <= r2; r++) {
    final row = s.rows[r] ??= XRow([], {});
    row.attrs.removeWhere((a) => a.name.local == 'ht' || a.name.local == 'customHeight');
    if (pt != null) {
      row.attrs
        ..add(XmlAttribute(XmlName('ht'), '${pt.clamp(0, 409)}'))
        ..add(XmlAttribute(XmlName('customHeight'), '1'));
    }
  }
}

void setRowsHidden(XSheet s, int r1, int r2, bool hide) {
  for (var r = r1; r <= r2; r++) {
    final row = s.rows[r];
    if (row == null && !hide) continue;
    final x = row ?? (s.rows[r] = XRow([], {}));
    x.attrs.removeWhere((a) => a.name.local == 'hidden');
    if (hide) x.attrs.add(XmlAttribute(XmlName('hidden'), '1'));
  }
}

/// عرض يناسب أطول نص معروض في الأعمدة.
void autoFitCols(XSheet s, int c1, int c2, String Function(int r, int c) shown) {
  for (var c = c1; c <= c2; c++) {
    var n = 0.0;
    for (final r in s.rows.keys) {
      if (s.cell(r, c) == null) continue;
      for (final l in shown(r, c).split('\n')) {
        // الحروف العريضة (عربي ولاتيني كبير) أوسع قليلاً من الأرقام
        var w = 0.0;
        for (final u in l.runes) {
          w += u >= 0x4E00 ? 2 : (u >= 0x0600 && u <= 0x06FF ? 1.05 : (u >= 0x41 && u <= 0x5A ? 1.2 : 1));
        }
        if (w > n) n = w;
      }
    }
    if (n > 0) setColWidth(s, c, c, (n + 2).clamp(4, 80).toDouble());
  }
}

// ───────────────────────── إعداد الصفحة ─────────────────────────

/// أحجام الورق في إكسل: الرقم والاسم.
const xPapers = <(int, String)>[(9, 'A4'), (8, 'A3'), (11, 'A5'), (1, 'Letter'), (5, 'Legal')];

class XPageSetup {
  const XPageSetup({
    this.landscape = false,
    this.paper = 9,
    this.margins = const (0.7, 0.7, 0.75, 0.75),
    this.fitWidth = 0,
    this.fitHeight = 0,
    this.scale = 100,
    this.centerH = false,
    this.centerV = false,
    this.gridLines = false,
    this.headings = false,
    this.header = '',
    this.footer = '',
    this.printArea,
    this.titleRows,
  });

  final bool landscape, centerH, centerV, gridLines, headings;
  final int paper;

  /// يسار، يمين، أعلى، أسفل بالإنش.
  final (double, double, double, double) margins;

  /// عدد صفحات العرض والطول (0 = بلا ملاءمة، ويُستعمل [scale]).
  final int fitWidth, fitHeight, scale;

  /// نصوص الرأس والتذييل: {n} الصفحة، {total} العدد، {date} التاريخ، {name} اسم الورقة.
  final String header, footer;

  /// نطاق الطباعة A1:F30، والصفوف المتكررة أعلى كل صفحة (من 1): (1، 1).
  final String? printArea;
  final (int, int)? titleRows;

  static const _codes = {'{n}': '&P', '{total}': '&N', '{date}': '&D', '{name}': '&A'};
  static String encode(String t) {
    if (t.trim().isEmpty) return '';
    var x = t.replaceAll('&', '&&');
    _codes.forEach((k, v) => x = x.replaceAll(k, v));
    return '&C$x';
  }

  static String decode(String t) {
    final m = RegExp(r'&C(.*?)(?=&[LR]|$)', dotAll: true).firstMatch(t);
    var x = m == null ? (t.startsWith('&') ? '' : t) : m[1]!;
    x = x.replaceAll('&&', '\u0001');
    _codes.forEach((k, v) => x = x.replaceAll(v, k));
    return x.replaceAll(RegExp(r'&"[^"]*"|&\d+|&[BIUEKSXY]'), '').replaceAll('\u0001', '&');
  }
}

XPageSetup pageSetupOf(XSheet s) {
  final root = s.doc.rootElement;
  final ps = _kid(root, 'pageSetup'), pm = _kid(root, 'pageMargins'), po = _kid(root, 'printOptions'), hf = _kid(root, 'headerFooter');
  final fit = _kid(_kid(root, 'sheetPr'), 'pageSetUpPr')?.getAttribute('fitToPage') == '1';
  double m(String a, double d) => double.tryParse(pm?.getAttribute(a) ?? '') ?? d;
  int i(String a, int d) => int.tryParse(ps?.getAttribute(a) ?? '') ?? d;
  bool on(String a) => po?.getAttribute(a) == '1' || po?.getAttribute(a) == 'true';
  String? area;
  (int, int)? titles;
  for (final d in s.pkg.workbook.descendants.whereType<XmlElement>().where((e) => e.localName == 'definedName' && e.getAttribute('localSheetId') == '${s.index}')) {
    final t = d.innerText.split('!').last.replaceAll(r'$', '');
    if (d.getAttribute('name') == '_xlnm.Print_Area') area = t;
    if (d.getAttribute('name') == '_xlnm.Print_Titles') {
      final r = RegExp(r'^(\d+):(\d+)$').firstMatch(t);
      if (r != null) titles = (int.parse(r[1]!), int.parse(r[2]!));
    }
  }
  return XPageSetup(
    landscape: ps?.getAttribute('orientation') == 'landscape',
    paper: i('paperSize', 9),
    margins: (m('left', 0.7), m('right', 0.7), m('top', 0.75), m('bottom', 0.75)),
    fitWidth: fit ? i('fitToWidth', 1) : 0,
    fitHeight: fit ? i('fitToHeight', 1) : 0,
    scale: i('scale', 100),
    centerH: on('horizontalCentered'),
    centerV: on('verticalCentered'),
    gridLines: on('gridLines'),
    headings: on('headings'),
    header: XPageSetup.decode(_kid(hf, 'oddHeader')?.innerText ?? ''),
    footer: XPageSetup.decode(_kid(hf, 'oddFooter')?.innerText ?? ''),
    printArea: area,
    titleRows: titles,
  );
}

void applyPageSetup(XSheet s, XPageSetup p) {
  final fit = p.fitWidth > 0 || p.fitHeight > 0;
  final pr = s.element('sheetPr');
  pr.children.removeWhere((c) => c is XmlElement && c.localName == 'pageSetUpPr');
  if (fit) pr.children.add(_el('pageSetUpPr', {'fitToPage': '1'}));
  if (pr.children.isEmpty && pr.attributes.isEmpty) s.removeElement('sheetPr');
  final po = s.element('printOptions');
  for (final (a, v) in [('horizontalCentered', p.centerH), ('verticalCentered', p.centerV), ('headings', p.headings), ('gridLines', p.gridLines)]) {
    v ? po.setAttribute(a, '1') : po.removeAttribute(a);
  }
  if (po.attributes.isEmpty) s.removeElement('printOptions');
  final pm = s.element('pageMargins');
  final (l, r, t, b) = p.margins;
  for (final (a, v) in [('left', l), ('right', r), ('top', t), ('bottom', b)]) {
    pm.setAttribute(a, '$v');
  }
  for (final a in ['header', 'footer']) {
    if (pm.getAttribute(a) == null) pm.setAttribute(a, '0.3');
  }
  final ps = s.element('pageSetup');
  ps
    ..setAttribute('paperSize', '${p.paper}')
    ..setAttribute('orientation', p.landscape ? 'landscape' : 'portrait');
  for (final a in ['fitToWidth', 'fitToHeight', 'scale']) {
    ps.removeAttribute(a);
  }
  if (fit) {
    ps
      ..setAttribute('fitToWidth', '${p.fitWidth}')
      ..setAttribute('fitToHeight', '${p.fitHeight}');
  } else if (p.scale != 100) {
    ps.setAttribute('scale', '${p.scale.clamp(10, 400)}');
  }
  s.removeElement('headerFooter');
  final h = XPageSetup.encode(p.header), f = XPageSetup.encode(p.footer);
  if (h.isNotEmpty || f.isNotEmpty) {
    final hf = s.element('headerFooter');
    if (h.isNotEmpty) hf.children.add(_el('oddHeader', const {}, [XmlText(h)]));
    if (f.isNotEmpty) hf.children.add(_el('oddFooter', const {}, [XmlText(f)]));
  }
  final area = p.printArea == null ? null : parseRange(p.printArea!);
  String abs(int r, int c) => '\$${colLetters(c)}\$${r + 1}';
  setLocalName(s.pkg, s.index, '_xlnm.Print_Area', area == null ? null : '${sheetPrefix(s.name)}${abs(area.$1, area.$2)}:${abs(area.$3, area.$4)}');
  setLocalName(s.pkg, s.index, '_xlnm.Print_Titles', p.titleRows == null ? null : '${sheetPrefix(s.name)}\$${p.titleRows!.$1}:\$${p.titleRows!.$2}');
}

/// فاصل صفحات فوق الصف [r] وقبل العمود [c] (الأول منهما لا يحتاج فاصلاً).
void addPageBreak(XSheet s, int r, int c) {
  if (r == 0 && c == 0) throw const FormatException('اختر خلية غير الأولى: الفاصل يوضع فوقها وقبلها');
  void add(String list, int id, int max) {
    if (id <= 0) return;
    final l = s.element(list);
    if (l.childElements.any((e) => e.getAttribute('id') == '$id')) return;
    l.children.add(_el('brk', {'id': '$id', 'max': '$max', 'man': '1'}));
    l
      ..setAttribute('count', '${l.childElements.length}')
      ..setAttribute('manualBreakCount', '${l.childElements.length}');
  }

  add('rowBreaks', r, 16383);
  add('colBreaks', c, 1048575);
}

void clearPageBreaks(XSheet s) {
  s
    ..removeElement('rowBreaks')
    ..removeElement('colBreaks');
}

void setLocalName(XlsxPkg pkg, int sheet, String name, String? value) {
  final wb = pkg.workbook.rootElement;
  var dn = _kid(wb, 'definedNames');
  dn?.children.removeWhere((d) => d is XmlElement && d.getAttribute('name') == name && d.getAttribute('localSheetId') == '$sheet');
  if (value != null) {
    if (dn == null) {
      dn = _el('definedNames');
      wb.children.insert(wb.children.indexOf(_sheetsEl(pkg)) + 1, dn);
    }
    dn.children.add(_el('definedName', {'name': name, 'localSheetId': '$sheet'}, [XmlText(value)]));
  }
  if (dn != null && dn.childElements.isEmpty) wb.children.remove(dn);
}

/// الأسماء المعرّفة العامة (الاسم ← المرجع).
Map<String, String> workbookNames(XlsxPkg pkg) => {
      for (final d in pkg.workbook.descendants.whereType<XmlElement>().where((e) => e.localName == 'definedName'))
        if (d.getAttribute('localSheetId') == null && !(d.getAttribute('name') ?? '').startsWith('_xlnm.')) d.getAttribute('name')!: d.innerText,
    };

/// يضيف اسماً لنطاق أو يحذفه ([ref] = null). يرمي برسالة إذا الاسم غير صالح.
void setWorkbookName(XlsxPkg pkg, String name, String? ref) {
  final n = name.trim();
  if (!RegExp(r'^[A-Za-z_\u0621-\u064A][A-Za-z0-9_.\u0621-\u064A\u0660-\u0669]*$').hasMatch(n) || parseA1(n) != null || RegExp(r'^[rRcC]$').hasMatch(n)) {
    throw const FormatException('الاسم يبدأ بحرف، بلا فراغات، ولا يشبه عنوان خلية مثل A1');
  }
  final wb = pkg.workbook.rootElement;
  var dn = _kid(wb, 'definedNames');
  dn?.children.removeWhere((d) => d is XmlElement && d.getAttribute('localSheetId') == null && (d.getAttribute('name') ?? '').toLowerCase() == n.toLowerCase());
  if (ref != null) {
    if (dn == null) {
      dn = _el('definedNames');
      wb.children.insert(wb.children.indexOf(_sheetsEl(pkg)) + 1, dn);
    }
    dn.children.add(_el('definedName', {'name': n}, [XmlText(ref)]));
  }
  if (dn != null && dn.childElements.isEmpty) wb.children.remove(dn);
}

// ───────────────────────── التنسيق الشرطي ─────────────────────────

enum CondKind { greater, less, between, equal, contains, top, bottom, aboveAverage, belowAverage, scale, bars }

class XCondRule {
  const XCondRule(this.kind, {this.a = '', this.b = '', this.fill = 'FFC7CE', this.font = '9C0006'});
  final CondKind kind;

  /// القيمة أو النص أو العدد (للأعلى والأدنى).
  final String a, b;
  final String fill, font;
}

String _fxArg(String v) => v.trim().startsWith('=') ? v.trim().substring(1) : (textToNumber(v) != null ? '${textToNumber(v)}' : '"${v.replaceAll('"', '""')}"');

/// يضيف قاعدة تنسيق شرطي حقيقية (يتحدث لونها في إكسل مع تغيّر القيم).
void addCondRule(XSheet s, XStyles st, String ref, XCondRule r) {
  final root = s.doc.rootElement;
  var prio = 1;
  for (final e in root.descendants.whereType<XmlElement>().where((e) => e.localName == 'cfRule')) {
    final p = int.tryParse(e.getAttribute('priority') ?? '') ?? 0;
    if (p >= prio) prio = p + 1;
  }
  final first = ref.split(' ').first.split(':').first;
  final dxf = r.kind == CondKind.scale || r.kind == CondKind.bars ? null : st.addDxf(r.fill, r.font);
  XmlElement rule(String type, Map<String, String> a, [List<XmlNode> kids = const []]) =>
      _el('cfRule', {'type': type, if (dxf != null) 'dxfId': '$dxf', 'priority': '$prio', ...a}, kids);
  XmlElement f(String t) => _el('formula', const {}, [XmlText(t)]);
  if (const {CondKind.greater, CondKind.less, CondKind.equal, CondKind.between, CondKind.contains}.contains(r.kind) && r.a.trim().isEmpty) {
    throw const FormatException('اكتب القيمة');
  }
  if (r.kind == CondKind.between && r.b.trim().isEmpty) throw const FormatException('اكتب القيمة الثانية');
  final n = int.tryParse('${textToNumber(r.a) ?? 10}'.split('.').first) ?? 10;
  final XmlElement x = switch (r.kind) {
    CondKind.greater => rule('cellIs', {'operator': 'greaterThan'}, [f(_fxArg(r.a))]),
    CondKind.less => rule('cellIs', {'operator': 'lessThan'}, [f(_fxArg(r.a))]),
    CondKind.equal => rule('cellIs', {'operator': 'equal'}, [f(_fxArg(r.a))]),
    CondKind.between => rule('cellIs', {'operator': 'between'}, [f(_fxArg(r.a)), f(_fxArg(r.b))]),
    CondKind.contains => rule('containsText', {'operator': 'containsText', 'text': r.a}, [f('NOT(ISERROR(SEARCH("${r.a.replaceAll('"', '""')}",$first)))')]),
    CondKind.top => rule('top10', {'rank': '${n.clamp(1, 1000)}'}),
    CondKind.bottom => rule('top10', {'bottom': '1', 'rank': '${n.clamp(1, 1000)}'}),
    CondKind.aboveAverage => rule('aboveAverage', const {}),
    CondKind.belowAverage => rule('aboveAverage', const {'aboveAverage': '0'}),
    CondKind.scale => rule('colorScale', const {}, [
        _el('colorScale', const {}, [
          _el('cfvo', {'type': 'min'}), _el('cfvo', {'type': 'percentile', 'val': '50'}), _el('cfvo', {'type': 'max'}), //
          _el('color', {'rgb': 'FFF8696B'}), _el('color', {'rgb': 'FFFFEB84'}), _el('color', {'rgb': 'FF63BE7B'}),
        ]),
      ]),
    CondKind.bars => rule('dataBar', const {}, [
        _el('dataBar', const {}, [_el('cfvo', {'type': 'min'}), _el('cfvo', {'type': 'max'}), _el('color', {'rgb': 'FF638EC6'})]),
      ]),
  };
  final cf = _el('conditionalFormatting', {'sqref': ref}, [x]);
  final last = root.childElements.where((e) => e.localName == 'conditionalFormatting').lastOrNull;
  if (last != null) {
    root.children.insert(root.children.indexOf(last) + 1, cf);
  } else {
    final e = s.element('conditionalFormatting');
    root.children[root.children.indexOf(e)] = cf;
  }
}

/// يزيل كل قواعد التنسيق الشرطي التي تمس [ref] (أو كل الورقة إذا null). يرجع عددها.
int clearCondRules(XSheet s, [String? ref]) {
  final area = ref == null ? null : parseRange(ref);
  final root = s.doc.rootElement;
  var n = 0;
  for (final cf in root.childElements.where((e) => e.localName == 'conditionalFormatting').toList()) {
    if (area != null) {
      final hit = (cf.getAttribute('sqref') ?? '').split(' ').map(parseRange).whereType<(int, int, int, int)>().any((r) => r.$1 <= area.$3 && r.$3 >= area.$1 && r.$2 <= area.$4 && r.$4 >= area.$2);
      if (!hit) continue;
    }
    n += cf.childElements.length;
    root.children.remove(cf);
  }
  return n;
}

/// شكل خلية من التنسيق الشرطي: تعبئة ولون خط، ونسبة الشريط (0..1).
class CondLook {
  const CondLook({this.fill, this.font, this.bar});
  final String? fill, font;
  final double? bar;
}

/// يحسب التنسيق الشرطي للعرض في المحرر (القواعد المعروفة؛ وغيرها يبقى في الملف ويظهر في إكسل).
Map<(int, int), CondLook> condLooks(XSheet s, XStyles st) {
  final out = <(int, int), CondLook>{};
  final dxfs = st.items('dxfs');
  final rules = <(int, XmlElement, List<(int, int, int, int)>)>[
    for (final cf in s.doc.rootElement.childElements.where((e) => e.localName == 'conditionalFormatting'))
      for (final r in cf.childElements.where((e) => e.localName == 'cfRule'))
        (int.tryParse(r.getAttribute('priority') ?? '') ?? 0, r, [for (final p in (cf.getAttribute('sqref') ?? '').split(' ')) if (parseRange(p) case final x?) x]),
  ]..sort((a, b) => b.$1 - a.$1); // الأقل أولوية أولاً، فيكتب فوقها الأهم
  final maxR = s.maxRow, maxC = s.maxCol;
  for (final (_, r, areas) in rules) {
    final cells = <(int, int, XCell)>[
      for (final a in areas)
        for (var y = a.$1; y <= a.$3 && y <= maxR; y++)
          for (var x = a.$2; x <= a.$4 && x <= maxC; x++)
            if (s.cell(y, x) case final c? when !c.isBlank) (y, x, c),
    ];
    if (cells.isEmpty) continue;
    final di = int.tryParse(r.getAttribute('dxfId') ?? '');
    String? hex(XmlElement? e) {
      final v = e?.getAttribute('rgb');
      return v == null || v.length < 6 ? null : v.substring(v.length - 6).toUpperCase();
    }

    final d = di != null && di < dxfs.length ? dxfs[di] : null;
    final fill = hex(_kid(_kid(_kid(d, 'fill'), 'patternFill'), 'bgColor')) ?? hex(_kid(_kid(_kid(d, 'fill'), 'patternFill'), 'fgColor'));
    final look = CondLook(fill: fill, font: hex(_kid(_kid(d, 'font'), 'color')));
    void mark(Iterable<(int, int, XCell)> xs) {
      for (final c in xs) {
        out[(c.$1, c.$2)] = look;
      }
    }

    final nums = [for (final c in cells) if (c.$3.number != null) (c.$1, c.$2, c.$3.number!)];
    final fs = [for (final e in r.childElements) if (e.localName == 'formula') e.innerText.trim()];
    Object? lit(String f) {
      final n = num.tryParse(f);
      if (n != null) return n;
      if (f.length >= 2 && f.startsWith('"') && f.endsWith('"')) return f.substring(1, f.length - 1).replaceAll('""', '"');
      final p = parseA1(f);
      if (p != null) return s.cell(p.$1, p.$2)?.number ?? s.text(p.$1, p.$2);
      return null;
    }

    switch (r.getAttribute('type')) {
      case 'cellIs':
        final a = fs.isEmpty ? null : lit(fs[0]), b = fs.length > 1 ? lit(fs[1]) : null;
        if (a == null) continue;
        final op = r.getAttribute('operator');
        mark(cells.where((c) {
          final v = c.$3.number;
          if (a is num && v != null) {
            return switch (op) {
              'greaterThan' => v > a,
              'greaterThanOrEqual' => v >= a,
              'lessThan' => v < a,
              'lessThanOrEqual' => v <= a,
              'equal' => v == a,
              'notEqual' => v != a,
              'between' => b is num && v >= (a < b ? a : b) && v <= (a < b ? b : a),
              'notBetween' => b is num && !(v >= (a < b ? a : b) && v <= (a < b ? b : a)),
              _ => false,
            };
          }
          if (a is String && v == null) return op == 'equal' ? normCell(c.$3.text) == normCell(a) : (op == 'notEqual' && normCell(c.$3.text) != normCell(a));
          return op == 'notEqual';
        }));
      case 'containsText':
        final t = (r.getAttribute('text') ?? '').toLowerCase();
        if (t.isNotEmpty) mark(cells.where((c) => c.$3.text.toLowerCase().contains(t)));
      case 'top10':
        if (nums.isEmpty) continue;
        final low = r.getAttribute('bottom') == '1';
        var k = int.tryParse(r.getAttribute('rank') ?? '') ?? 10;
        if (r.getAttribute('percent') == '1') k = (nums.length * k / 100).floor().clamp(1, nums.length);
        final v = [for (final c in nums) c.$3]..sort();
        final edge = low ? v[(k - 1).clamp(0, v.length - 1)] : v[(v.length - k).clamp(0, v.length - 1)];
        mark([for (final c in cells) if (c.$3.number case final n? when low ? n <= edge : n >= edge) c]);
      case 'aboveAverage':
        if (nums.isEmpty) continue;
        final avg = nums.fold<num>(0, (a, c) => a + c.$3) / nums.length;
        final up = r.getAttribute('aboveAverage') != '0';
        mark([for (final c in cells) if (c.$3.number case final n? when up ? n > avg : n < avg) c]);
      case 'colorScale':
        final cols = [for (final e in r.descendants.whereType<XmlElement>()) if (e.localName == 'color') hex(e)];
        if (nums.isEmpty || cols.length < 2 || cols.contains(null)) continue;
        final v = [for (final c in nums) c.$3]..sort();
        final lo = v.first, hi = v.last, mid = v[v.length ~/ 2];
        for (final c in nums) {
          final String x;
          if (cols.length == 2 || hi == lo) {
            x = _mix(cols.first!, cols.last!, hi == lo ? 0.5 : (c.$3 - lo) / (hi - lo));
          } else {
            x = c.$3 <= mid ? _mix(cols[0]!, cols[1]!, mid == lo ? 1 : (c.$3 - lo) / (mid - lo)) : _mix(cols[1]!, cols[2]!, hi == mid ? 1 : (c.$3 - mid) / (hi - mid));
          }
          out[(c.$1, c.$2)] = CondLook(fill: x);
        }
      case 'dataBar':
        if (nums.isEmpty) continue;
        final hi = nums.map((c) => c.$3).reduce((a, b) => a > b ? a : b), lo0 = nums.map((c) => c.$3).reduce((a, b) => a < b ? a : b);
        final lo = lo0 > 0 ? 0 : lo0;
        final col = hex(r.descendants.whereType<XmlElement>().where((e) => e.localName == 'color').firstOrNull);
        for (final c in nums) {
          final had = out[(c.$1, c.$2)];
          out[(c.$1, c.$2)] = CondLook(fill: had?.fill, font: had?.font, bar: hi == lo ? 0 : (c.$3 - lo) / (hi - lo));
        }
        if (col == null) continue;
    }
  }
  return out;
}

String _mix(String a, String b, num t) {
  int ch(String h, int i) => int.parse(h.substring(i, i + 2), radix: 16);
  return [for (final i in [0, 2, 4]) (ch(a, i) + (ch(b, i) - ch(a, i)) * t).round().clamp(0, 255).toRadixString(16).padLeft(2, '0')].join().toUpperCase();
}

// ───────────────────────── التحقق من البيانات ─────────────────────────

enum ValidKind { list, whole, decimal, date, textLength }

class XValidation {
  const XValidation(this.kind, {this.items = const [], this.min, this.max, this.source, this.message = ''});
  final ValidKind kind;

  /// قيم القائمة المكتوبة، أو نطاقها [source] (مثل ‎=$A$2:$A$9 أو ورقة!A1:A5).
  final List<String> items;
  final String? source;
  final num? min, max;

  /// رسالة الخطأ عند قيمة غير مقبولة.
  final String message;
}

void setValidation(XSheet s, String ref, XValidation? v) {
  clearValidation(s, ref);
  if (v == null) return;
  final a = <String, String>{'type': switch (v.kind) { ValidKind.textLength => 'textLength', _ => v.kind.name }, 'allowBlank': '1', 'showInputMessage': '1', 'showErrorMessage': '1', 'sqref': ref};
  final kids = <XmlNode>[];
  XmlElement f(int n, String t) => _el('formula$n', const {}, [XmlText(t)]);
  if (v.kind == ValidKind.list) {
    if (v.source != null) {
      kids.add(f(1, v.source!.replaceFirst(RegExp('^='), '')));
    } else {
      final items = [for (final x in v.items) if (x.trim().isNotEmpty) x.trim()];
      if (items.isEmpty) throw const FormatException('اكتب خياراً واحداً على الأقل');
      if (items.any((x) => x.contains(','))) throw const FormatException('لا تُستعمل الفاصلة , داخل الخيار. اكتب الخيارات في خلايا واختر نطاقها');
      final joined = items.join(',');
      if (joined.length > 255) throw const FormatException('الخيارات أطول من 255 حرفاً: اكتبها في خلايا واختر نطاقها');
      kids.add(f(1, '"${joined.replaceAll('"', '""')}"'));
    }
  } else {
    if (v.min == null && v.max == null) throw const FormatException('اكتب الحد الأدنى أو الأعلى');
    a['operator'] = v.min != null && v.max != null ? 'between' : (v.min != null ? 'greaterThanOrEqual' : 'lessThanOrEqual');
    kids.add(f(1, numText(v.min ?? v.max!)));
    if (v.min != null && v.max != null) kids.add(f(2, numText(v.max!)));
  }
  if (v.message.trim().isNotEmpty) {
    a['errorTitle'] = 'قيمة غير مقبولة';
    a['error'] = v.message.trim();
  }
  final dv = s.element('dataValidations');
  dv.children.add(_el('dataValidation', a, kids));
  dv.setAttribute('count', '${dv.childElements.length}');
}

/// يزيل التحقق عن [ref] (القاعدة التي تمتد خارجه تبقى على باقيها).
void clearValidation(XSheet s, String ref) {
  final area = parseRange(ref);
  final dv = _kid(s.doc.rootElement, 'dataValidations');
  if (dv == null || area == null) return;
  for (final e in dv.childElements.toList()) {
    final left = <String>[];
    for (final p in (e.getAttribute('sqref') ?? '').split(' ')) {
      final r = parseRange(p);
      if (r == null) continue;
      if (r.$1 > area.$3 || r.$3 < area.$1 || r.$2 > area.$4 || r.$4 < area.$2) {
        left.add(p);
        continue;
      }
      // ما بقي حول المستطيل المحذوف
      if (r.$1 < area.$1) left.add(rangeRef(r.$1, r.$2, area.$1 - 1, r.$4));
      if (r.$3 > area.$3) left.add(rangeRef(area.$3 + 1, r.$2, r.$3, r.$4));
      final y1 = r.$1 < area.$1 ? area.$1 : r.$1, y2 = r.$3 > area.$3 ? area.$3 : r.$3;
      if (r.$2 < area.$2) left.add(rangeRef(y1, r.$2, y2, area.$2 - 1));
      if (r.$4 > area.$4) left.add(rangeRef(y1, area.$4 + 1, y2, r.$4));
    }
    if (left.isEmpty) {
      dv.children.remove(e);
    } else {
      e.setAttribute('sqref', left.join(' '));
    }
  }
  if (dv.childElements.isEmpty) {
    s.removeElement('dataValidations');
  } else {
    dv.setAttribute('count', '${dv.childElements.length}');
  }
}

/// قاعدة التحقق على الخلية، أو null.
XValidation? validationAt(XSheet s, int r, int c) {
  for (final e in _kid(s.doc.rootElement, 'dataValidations')?.childElements ?? const <XmlElement>[]) {
    if (!(e.getAttribute('sqref') ?? '').split(' ').map(parseRange).whereType<(int, int, int, int)>().any((x) => r >= x.$1 && r <= x.$3 && c >= x.$2 && c <= x.$4)) continue;
    final f1 = _kid(e, 'formula1')?.innerText ?? '', f2 = _kid(e, 'formula2')?.innerText;
    final msg = e.getAttribute('error') ?? '';
    final op = e.getAttribute('operator') ?? 'between';
    final kind = switch (e.getAttribute('type')) { 'list' => ValidKind.list, 'whole' => ValidKind.whole, 'decimal' => ValidKind.decimal, 'date' => ValidKind.date, 'textLength' => ValidKind.textLength, _ => null };
    if (kind == null) return null;
    if (kind == ValidKind.list) {
      if (f1.startsWith('"')) return XValidation(kind, items: f1.substring(1, f1.length - 1).replaceAll('""', '"').split(','), message: msg);
      return XValidation(kind, source: f1, message: msg);
    }
    final a = num.tryParse(f1), b = f2 == null ? null : num.tryParse(f2);
    return switch (op) {
      'between' => XValidation(kind, min: a, max: b, message: msg),
      'greaterThanOrEqual' => XValidation(kind, min: a, message: msg),
      'lessThanOrEqual' => XValidation(kind, max: a, message: msg),
      _ => null,
    };
  }
  return null;
}

/// خيارات قائمة الخلية (من النص أو من نطاقها).
List<String> validationItems(XSheet s, XValidation v) {
  if (v.source == null) return v.items;
  var src = v.source!.replaceAll(r'$', '');
  var sheet = s;
  if (src.contains('!')) {
    final name = src.substring(0, src.lastIndexOf('!')).replaceAll(RegExp("^'|'\$"), '').replaceAll("''", "'");
    final i = s.pkg.sheets.indexWhere((x) => x.name.toLowerCase() == name.toLowerCase());
    if (i < 0) return const [];
    if (i != s.index) sheet = s.pkg.sheet(i);
    src = src.substring(src.lastIndexOf('!') + 1);
  } else if (workbookNames(s.pkg)[src] case final n?) {
    return validationItems(s, XValidation(ValidKind.list, source: n));
  }
  final r = parseRange(src);
  if (r == null) return const [];
  return [
    for (var y = r.$1; y <= r.$3 && y - r.$1 < 2000; y++)
      for (var x = r.$2; x <= r.$4; x++)
        if (sheet.text(y, x).trim().isNotEmpty) sheet.text(y, x),
  ];
}

/// هل القيمة [text] مقبولة؟ null = نعم، وإلا رسالة الرفض.
String? validationProblem(XSheet s, XValidation v, String text) {
  if (text.trim().isEmpty || text.trim().startsWith('=')) return null;
  final n = textToNumber(text);
  String range(String unit) => v.min != null && v.max != null ? 'من ${numText(v.min!)} إلى ${numText(v.max!)}$unit' : (v.min != null ? '${numText(v.min!)}$unit أو أكثر' : '${numText(v.max!)}$unit أو أقل');
  bool out(num x) => (v.min != null && x < v.min!) || (v.max != null && x > v.max!);
  final bad = switch (v.kind) {
    ValidKind.list => validationItems(s, v).any((x) => normCell(x) == normCell(text)) ? null : 'اختر من القائمة: ${validationItems(s, v).take(8).join('، ')}',
    ValidKind.whole => n == null || n != n.roundToDouble() || out(n) ? 'اكتب عدداً صحيحاً ${range('')}' : null,
    ValidKind.decimal => n == null || out(n) ? 'اكتب رقماً ${range('')}' : null,
    ValidKind.date => n == null || out(n) ? 'اكتب تاريخاً ضمن المدة المحددة' : null,
    ValidKind.textLength => out(text.trim().length) ? 'طول النص ${range(' حرفاً')}' : null,
  };
  return bad == null ? null : (v.message.isNotEmpty ? v.message : bad);
}

// ───────────────────────── الارتباطات ─────────────────────────

const _relHyper = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships/hyperlink';

String? linkAt(XSheet s, int r, int c) {
  for (final h in _kid(s.doc.rootElement, 'hyperlinks')?.childElements ?? const <XmlElement>[]) {
    final a = parseRange(h.getAttribute('ref') ?? '');
    if (a == null || r < a.$1 || r > a.$3 || c < a.$2 || c > a.$4) continue;
    final id = h.attributes.where((x) => x.name.local == 'id').map((x) => x.value).firstOrNull;
    if (id == null) return h.getAttribute('location');
    return s.pkg.rels(s.pkg.sheets[s.index].path).rootElement.childElements.where((e) => e.getAttribute('Id') == id).firstOrNull?.getAttribute('Target');
  }
  return null;
}

/// رابط على خلية: موقع أو بريد، أو مكان في الملف (مثل ورقة!A1). null = إزالة.
void setLink(XSheet s, int r, int c, String? target) {
  final ref = a1(r, c);
  final old = _kid(s.doc.rootElement, 'hyperlinks');
  old?.children.removeWhere((h) => h is XmlElement && h.getAttribute('ref') == ref);
  if (target == null || target.trim().isEmpty) {
    if (old != null && old.childElements.isEmpty) s.removeElement('hyperlinks');
    return;
  }
  var t = target.trim();
  final hl = s.element('hyperlinks');
  final inside = RegExp(r"^(?:'[^']+'|[^!\s]+)!\$?[A-Za-z]{1,3}\$?\d+").hasMatch(t) || parseA1(t) != null;
  if (inside) {
    hl.children.add(_el('hyperlink', {'ref': ref, 'location': parseA1(t) != null ? '${sheetPrefix(s.name)}$t' : t}));
    return;
  }
  if (RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(t)) t = 'mailto:$t';
  if (!RegExp(r'^(https?|mailto|tel|ftp):', caseSensitive: false).hasMatch(t)) t = 'https://$t';
  final uri = Uri.tryParse(t);
  if (uri == null || (uri.scheme.startsWith('http') && !uri.host.contains('.'))) throw const FormatException('الرابط غير صحيح');
  final path = s.pkg.sheets[s.index].path;
  final rid = s.pkg.addRel(path, _relHyper, uri.toString());
  s.pkg.rels(path).rootElement.childElements.last.setAttribute('TargetMode', 'External');
  final root = s.doc.rootElement;
  if (!root.attributes.any((a) => a.name.qualified == 'xmlns:r')) root.attributes.add(XmlAttribute(XmlName.fromString('xmlns:r'), XlsxPkg.nsR));
  hl.children.add(XmlElement(XmlName('hyperlink'), [XmlAttribute(XmlName('ref'), ref), XmlAttribute(XmlName.fromString('r:id'), rid)]));
}

// ───────────────────────── التعليقات ─────────────────────────

const _relComments = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships/comments';
const _relVml = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships/vmlDrawing';

String? _commentsPart(XSheet s) {
  final path = s.pkg.sheets[s.index].path;
  for (final r in s.pkg.rels(path).rootElement.childElements) {
    if ((r.getAttribute('Type') ?? '').endsWith('/comments')) return s.pkg.relTargets(path)[r.getAttribute('Id')];
  }
  return null;
}

/// تعليقات الورقة (الخلية ← النص).
Map<(int, int), String> commentsOf(XSheet s) {
  final p = _commentsPart(s);
  final d = p == null ? null : s.pkg.xml(p);
  return {
    for (final c in d?.descendants.whereType<XmlElement>().where((e) => e.localName == 'comment') ?? const <XmlElement>[])
      if (parseA1(c.getAttribute('ref') ?? '') case final k?) k: [for (final t in c.descendants.whereType<XmlElement>()) if (t.localName == 't') t.innerText].join(),
  };
}

/// يكتب تعليقاً على الخلية أو يحذفه (نص فارغ). تُكتب كل التعليقات من جديد مع أشكالها ليعرضها إكسل.
void setComment(XSheet s, int r, int c, String text) {
  final all = commentsOf(s);
  if (text.trim().isEmpty) {
    all.remove((r, c));
  } else {
    all[(r, c)] = text.trim();
  }
  final pkg = s.pkg, path = pkg.sheets[s.index].path;
  var part = _commentsPart(s);
  final rels = pkg.rels(path).rootElement;
  void dropVml() {
    final ld = _kid(s.doc.rootElement, 'legacyDrawing');
    if (ld == null) return;
    final id = ld.attributes.where((a) => a.name.local == 'id').map((a) => a.value).firstOrNull;
    final t = pkg.relTargets(path)[id];
    rels.children.removeWhere((x) => x is XmlElement && x.getAttribute('Id') == id);
    if (t != null) pkg.dropPart(t);
    s.removeElement('legacyDrawing');
  }

  dropVml();
  if (all.isEmpty) {
    if (part != null) {
      rels.children.removeWhere((x) => x is XmlElement && (x.getAttribute('Type') ?? '').endsWith('/comments'));
      pkg.dropPart(part);
      pkg.removeOverride(part);
    }
    return;
  }
  if (part == null) {
    part = pkg.freeName('xl', 'comments', 'xml');
    pkg.parts[part] = pkg.parts[part] ?? xmlBytes('');
    pkg.ensureOverride(part, 'application/vnd.openxmlformats-officedocument.spreadsheetml.comments+xml');
    pkg.addRel(path, _relComments, '../${part.substring(3)}');
  }
  final keys = all.keys.toList()..sort((a, b) => a.$1 != b.$1 ? a.$1 - b.$1 : a.$2 - b.$2);
  pkg.setXml(
      part,
      XmlDocument.parse('<?xml version="1.0" encoding="UTF-8" standalone="yes"?><comments xmlns="${XlsxPkg.ns}"><authors><author>NEXA</author></authors><commentList>'
          '${[for (final k in keys) '<comment ref="${a1(k.$1, k.$2)}" authorId="0"><text><r><rPr><sz val="10"/><rFont val="Tahoma"/></rPr><t xml:space="preserve">${xesc(all[k]!)}</t></r></text></comment>'].join()}</commentList></comments>'));
  final vml = pkg.freeName('xl/drawings', 'vmlDrawing', 'vml');
  final sb = StringBuffer('<xml xmlns:v="urn:schemas-microsoft-com:vml" xmlns:o="urn:schemas-microsoft-com:office:office" xmlns:x="urn:schemas-microsoft-com:office:excel">'
      '<o:shapelayout v:ext="edit"><o:idmap v:ext="edit" data="1"/></o:shapelayout>'
      '<v:shapetype id="_x0000_t202" coordsize="21600,21600" o:spt="202" path="m,l,21600r21600,l21600,xe"><v:stroke joinstyle="miter"/><v:path gradientshapeok="t" o:connecttype="rect"/></v:shapetype>');
  var id = 1025;
  for (final k in keys) {
    sb.write('<v:shape id="_x0000_s${id++}" type="#_x0000_t202" style="position:absolute;margin-left:60pt;margin-top:2pt;width:150pt;height:70pt;z-index:${id - 1025};visibility:hidden" fillcolor="#ffffe1" o:insetmode="auto">'
        '<v:fill color2="#ffffe1"/><v:shadow on="t" color="black" obscured="t"/><v:path o:connecttype="none"/><v:textbox style="mso-direction-alt:auto"><div style="text-align:right"></div></v:textbox>'
        '<x:ClientData ObjectType="Note"><x:MoveWithCells/><x:SizeWithCells/><x:Anchor>${k.$2 + 1}, 15, ${k.$1}, 2, ${k.$2 + 3}, 31, ${k.$1 + 4}, 1</x:Anchor><x:AutoFill>False</x:AutoFill><x:Row>${k.$1}</x:Row><x:Column>${k.$2}</x:Column></x:ClientData></v:shape>');
  }
  sb.write('</xml>');
  pkg.parts[vml] = xmlBytes('$sb');
  final ct = pkg.xml('[Content_Types].xml')!.rootElement;
  if (!ct.childElements.any((e) => e.localName == 'Default' && e.getAttribute('Extension') == 'vml')) {
    ct.children.insert(0, _el('Default', {'Extension': 'vml', 'ContentType': 'application/vnd.openxmlformats-officedocument.vmlDrawing'}));
  }
  final rid = pkg.addRel(path, _relVml, '../${vml.substring(3)}');
  final root = s.doc.rootElement;
  if (!root.attributes.any((a) => a.name.qualified == 'xmlns:r')) root.attributes.add(XmlAttribute(XmlName.fromString('xmlns:r'), XlsxPkg.nsR));
  s.element('legacyDrawing').attributes
    ..clear()
    ..add(XmlAttribute(XmlName.fromString('r:id'), rid));
}

// ───────────────────────── الحماية ─────────────────────────

bool sheetProtected(XSheet s) => _kid(s.doc.rootElement, 'sheetProtection')?.getAttribute('sheet') == '1';

/// بصمة كلمة سر حماية الورقة كما يحسبها إكسل (الطريقة القديمة التي تقبلها كل الإصدارات).
String protectionHash(String password) {
  var h = 0;
  final u = password.codeUnits;
  for (var i = u.length - 1; i >= 0; i--) {
    h = ((h >> 14) & 1) | ((h << 1) & 0x7FFF);
    h ^= u[i] & 0xFF;
  }
  h = ((h >> 14) & 1) | ((h << 1) & 0x7FFF);
  h ^= u.length;
  h ^= 0xCE4B;
  return h.toRadixString(16).toUpperCase().padLeft(4, '0');
}

void protectSheet(XSheet s, {String password = ''}) {
  s.removeElement('sheetProtection');
  final e = s.element('sheetProtection');
  if (password.isNotEmpty) e.setAttribute('password', protectionHash(password));
  e
    ..setAttribute('sheet', '1')
    ..setAttribute('objects', '1')
    ..setAttribute('scenarios', '1');
}

/// يزيل الحماية. كلمة السر الخاطئة ترمي رسالة.
void unprotectSheet(XSheet s, {String password = ''}) {
  final e = _kid(s.doc.rootElement, 'sheetProtection');
  if (e == null) return;
  final h = e.getAttribute('password');
  if (h != null && h.toUpperCase().padLeft(4, '0') != protectionHash(password)) throw const FormatException('كلمة سر الورقة خاطئة');
  if (h == null && e.getAttribute('hashValue') != null) throw const FormatException('هذه الورقة محمية بكلمة سر من إكسل: أزل الحماية من إكسل نفسه');
  s.removeElement('sheetProtection');
}

// ───────────────────────── التعبئة ─────────────────────────

/// تعبئة التحديد (r1,c1)..(r2,c2) من أول صف (لأسفل) أو أول عمود (جانباً): المعادلات تنزاح، والأرقام والتواريخ
/// تتسلسل إذا [series]. يرجع عدد الخلايا.
int fillRange(XSheet s, int r1, int c1, int r2, int c2, {bool down = true, bool series = false}) {
  var n = 0;
  final lines = down ? c2 - c1 + 1 : r2 - r1 + 1, len = down ? r2 - r1 + 1 : c2 - c1 + 1;
  for (var l = 0; l < lines; l++) {
    XCell? at(int i) => down ? s.cell(r1 + i, c1 + l) : s.cell(r1 + l, c1 + i);
    final first = at(0);
    if (first == null) continue;
    var seed = 1;
    num step = 1;
    if (series) {
      final a = first.formula == null ? first.number : null, b = at(1)?.formula == null ? at(1)?.number : null;
      if (a != null && b != null && len > 2) {
        seed = 2;
        step = b - a;
      }
    }
    final text = series && first.kind == XKind.str ? RegExp(r'^(.*?)([0-9٠-٩]+)$').firstMatch(first.text) : null;
    for (var i = seed; i < len; i++) {
      final x = first.copy();
      if (x.formula != null) {
        x
          ..formula = shiftFormula(x.formula!, down ? i : 0, down ? 0 : i)
          ..text = '';
      } else if (series && x.kind == XKind.num) {
        final v = first.number! + step * i;
        x.text = numText(v is double ? double.parse(v.toStringAsPrecision(14)) : v);
      } else if (text != null) {
        final ar = text[2]!.contains(RegExp('[٠-٩]'));
        final west = text[2]!.replaceAllMapped(RegExp('[٠-٩]'), (m) => '${m[0]!.codeUnitAt(0) - 0x660}');
        var d = '${int.parse(west) + i}'.padLeft(west.length, '0');
        if (ar) d = d.replaceAllMapped(RegExp('[0-9]'), (m) => String.fromCharCode(0x660 + int.parse(m[0]!)));
        x.text = '${text[1]}$d';
      }
      down ? s.set(r1 + i, c1 + l, XCell(x.kind, x.text, formula: x.formula, style: x.style)) : s.set(r1 + l, c1 + i, XCell(x.kind, x.text, formula: x.formula, style: x.style));
      n++;
    }
  }
  return n;
}

// ───────────────────────── ملخص محوري ─────────────────────────

/// ورقة ملخص مثل الجدول المحوري: صف لكل قيمة في [rowCol]، وعمود لكل قيمة في [colCol] إن وُجد، والحساب بمعادلات
/// حقيقية (SUMIFS وأخواتها) تتحدث مع البيانات. ترجع رقم الورقة الجديدة.
int pivotSheet(XlsxPkg pkg, XSheet src, {required int header, required int last, required int rowCol, int? colCol, required int valCol, required String fn}) {
  List<String> distinct(int c) {
    final seen = <String>{};
    return [
      for (var r = header + 1; r <= last; r++)
        if (src.text(r, c).trim().isNotEmpty && seen.add(normCell(src.text(r, c)))) src.text(r, c),
    ]..sort((a, b) {
        final x = num.tryParse(a), y = num.tryParse(b);
        return x != null && y != null ? x.compareTo(y) : a.compareTo(b);
      });
  }

  final rows = distinct(rowCol), cols = colCol == null ? const <String>[] : distinct(colCol);
  if (rows.isEmpty) throw const FormatException('عمود الصفوف فارغ');
  if (cols.length > 200) throw const FormatException('قيم عمود الأعمدة أكثر من 200: اختر عموداً آخر');
  final name = freeSheetName(pkg, 'ملخص');
  final at = addSheet(pkg, name, after: src.index, rtl: sheetRtl(src));
  final s = pkg.sheet(at), st = XStyles(pkg), pre = sheetPrefix(src.name);
  String col(int c) => '$pre\$${colLetters(c)}\$${header + 2}:\$${colLetters(c)}\$${last + 1}';
  final head = st.restyle(0, bold: true, fill: 'D9E2F3', border: 'all', hAlign: 'center'), body = st.restyle(0, border: 'all');
  final valueStyle = src.cell(header + 1, valCol)?.style;
  final num1 = st.restyle(0, border: 'all', numFmt: fn == 'COUNT' ? '#,##0' : (valueStyle == null ? '#,##0.##' : st.look(valueStyle).numFmt)), total = st.restyle(num1, bold: true, fill: 'F2F2F2');
  XCell typed(String t, int style) => num.tryParse(t) != null ? XCell(XKind.num, t, style: style) : XCell.ofText(t, style: style);
  final width = cols.isEmpty ? 1 : cols.length;
  const labels = {'SUM': 'المجموع', 'AVERAGE': 'المعدل', 'COUNT': 'العدد', 'MIN': 'الأصغر', 'MAX': 'الأكبر'};
  s.set(0, 0, XCell.ofText(src.text(header, rowCol), style: head));
  for (var c = 0; c < width; c++) {
    s.set(0, c + 1, cols.isEmpty ? XCell.ofText('${labels[fn]}: ${src.text(header, valCol)}', style: head) : typed(cols[c], head));
  }
  if (cols.isNotEmpty) s.set(0, width + 1, XCell.ofText('الإجمالي', style: head));
  String f(String? rowRef, String? colRef) {
    final conds = [if (rowRef != null) '${col(rowCol)},$rowRef', if (colRef != null) '${col(colCol!)},$colRef'].join(',');
    if (conds.isEmpty) return fn == 'COUNT' ? 'COUNTA(${col(valCol)})' : '$fn(${col(valCol)})';
    final body = switch (fn) { 'COUNT' => 'COUNTIFS($conds)', 'AVERAGE' => 'AVERAGEIFS(${col(valCol)},$conds)', 'MIN' => 'MINIFS(${col(valCol)},$conds)', 'MAX' => 'MAXIFS(${col(valCol)},$conds)', _ => 'SUMIFS(${col(valCol)},$conds)' };
    return fn == 'AVERAGE' ? 'IFERROR($body,0)' : body;
  }

  for (var r = 0; r <= rows.length; r++) {
    final end = r == rows.length;
    s.set(r + 1, 0, end ? XCell.ofText('الإجمالي', style: total) : typed(rows[r], body));
    for (var c = 0; c <= width; c++) {
      if (cols.isEmpty && c > 0) break;
      final all = cols.isEmpty || c == width;
      s.set(r + 1, c + 1, XCell(XKind.num, '0', formula: f(end ? null : '\$A${r + 2}', all ? null : '${colLetters(c + 1)}\$1'), style: end || (all && cols.isNotEmpty) ? total : num1));
    }
  }
  setColWidth(s, 0, 0, 22);
  setColWidth(s, 1, width + 1, 14);
  freeze(s, 1, 1);
  s.write();
  return at;
}

/// الورقة كصفحة HTML بشكلها (الألوان والخطوط والحدود والدمج).
String sheetToHtml(XSheet s, XStyles st, String title) {
  final b = StringBuffer('<!DOCTYPE html><html lang="ar" dir="${sheetRtl(s) ? 'rtl' : 'ltr'}"><head><meta charset="utf-8"><title>${xesc(title)}</title>'
      '<style>body{font-family:Tahoma,Arial,sans-serif;margin:24px}table{border-collapse:collapse}td{padding:2px 6px;font-size:11pt;vertical-align:bottom;white-space:nowrap}</style></head><body><table>');
  final skip = <(int, int)>{}, span = <(int, int), (int, int)>{};
  for (final m in s.merges) {
    final r = parseRange(m);
    if (r == null) continue;
    span[(r.$1, r.$2)] = (r.$3 - r.$1 + 1, r.$4 - r.$2 + 1);
    for (var y = r.$1; y <= r.$3; y++) {
      for (var x = r.$2; x <= r.$4; x++) {
        if (y != r.$1 || x != r.$2) skip.add((y, x));
      }
    }
  }
  final maxC = s.maxCol, hidden = hiddenCols(s), styles = <int, String>{};
  String css(int i) => styles[i] ??= () {
        final l = st.look(i);
        String side(String n, XSide? x) => x == null ? '' : 'border-$n:${x.$1 == 'thick' ? 3 : (x.$1.startsWith('medium') ? 2 : 1)}px ${x.$1 == 'double' ? 'double' : (x.$1.contains('ash') ? 'dashed' : (x.$1 == 'dotted' || x.$1 == 'hair' ? 'dotted' : 'solid'))} #${x.$2};';
        return [
          if (l.bold) 'font-weight:bold;',
          if (l.italic) 'font-style:italic;',
          if (l.underline || l.strike) 'text-decoration:${[if (l.underline) 'underline', if (l.strike) 'line-through'].join(' ')};',
          if (l.size != null) 'font-size:${l.size}pt;',
          if (l.font != null) "font-family:'${xesc(l.font!)}',Tahoma,sans-serif;",
          if (l.color != null) 'color:#${l.color};',
          if (l.fill != null) 'background:#${l.fill};',
          if (const {'left', 'right', 'center'}.contains(l.hAlign)) 'text-align:${l.hAlign};',
          if (l.vAlign != null) 'vertical-align:${l.vAlign == 'center' ? 'middle' : 'top'};',
          if (l.wrap) 'white-space:pre-wrap;',
          side('inline-start', l.start), side('inline-end', l.end), side('top', l.top), side('bottom', l.bottom), //
        ].join();
      }();
  for (var r = 0; r <= s.maxRow; r++) {
    if (rowHidden(s, r)) continue;
    b.write('<tr>');
    for (var c = 0; c <= maxC; c++) {
      if (hidden.contains(c) || skip.contains((r, c))) continue;
      final x = s.cell(r, c), sp = span[(r, c)];
      final style = x?.style == null ? '' : css(x!.style!);
      final num = x?.kind == XKind.num && !style.contains('text-align') ? 'text-align:right;' : '';
      b.write('<td${sp == null ? '' : ' rowspan="${sp.$1}" colspan="${sp.$2}"'}${style.isEmpty && num.isEmpty ? '' : ' style="$style$num"'}>');
      if (x != null) b.write(xesc(x.kind == XKind.num ? formatValue(x.text, st.look(x.style ?? 0).numFmt) : x.text).replaceAll('\n', '<br>'));
      b.write('</td>');
    }
    b.write('</tr>');
  }
  b.write('</table></body></html>');
  return '$b';
}
