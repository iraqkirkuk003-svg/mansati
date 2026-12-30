import 'package:xml/xml.dart';

import 'excel_ops.dart' show normCell;
import 'formula_refs.dart';
import 'xlsx_pkg.dart';
import 'xlsx_styles.dart';

/// أدوات محرر إكسل: شكل الخلية (الخط واللون والتعبئة والحدود والمحاذاة وتنسيق الرقم)، إدراج الصفوف والأعمدة،
/// التصفية، وتمييز الخلايا المكررة (تنسيق شرطي حقيقي مثل إكسل).

class CellLook {
  const CellLook({this.bold = false, this.italic = false, this.underline = false, this.strike = false, this.font, this.size, this.color, this.fill, this.hAlign, this.wrap = false, this.numFmt = 'General', this.border = false});
  final bool bold, italic, underline, strike, wrap, border;
  final String? font;
  final double? size;

  /// RRGGBB.
  final String? color, fill;

  /// left / center / right، أو null (عام).
  final String? hAlign;
  final String numFmt;
}

String? _rgb(XmlElement? e) {
  final v = e?.getAttribute('rgb');
  if (v == null || v.length < 6) return null;
  return v.substring(v.length - 6).toUpperCase();
}

extension XStylesEdit on XStyles {
  /// شكل التنسيق رقم [xfi] (للعرض في المحرر).
  CellLook look(int xfi) {
    final x = xf(xfi);
    final fonts = items('fonts');
    final fid = int.tryParse(x.getAttribute('fontId') ?? '0') ?? 0;
    final f = fid < fonts.length ? fonts[fid] : null;
    XmlElement? fc(String n) => f?.childElements.where((e) => e.localName == n).firstOrNull;
    bool on(String n) {
      final e = fc(n);
      if (e == null) return false;
      final v = e.getAttribute('val');
      return v == null || v == '1' || v == 'true';
    }

    final fills = items('fills');
    final flid = int.tryParse(x.getAttribute('fillId') ?? '0') ?? 0;
    final pf = flid < fills.length ? fills[flid].childElements.where((e) => e.localName == 'patternFill').firstOrNull : null;
    String? fill;
    if (pf != null && pf.getAttribute('patternType') == 'solid') fill = _rgb(pf.childElements.where((e) => e.localName == 'fgColor').firstOrNull);
    final al = x.childElements.where((e) => e.localName == 'alignment').firstOrNull;
    final borders = items('borders');
    final bid = int.tryParse(x.getAttribute('borderId') ?? '0') ?? 0;
    final b = bid < borders.length ? borders[bid] : null;
    final hasBorder = b != null && b.childElements.any((e) => const {'left', 'right', 'top', 'bottom'}.contains(e.localName) && e.getAttribute('style') != null);
    final u = fc('u');
    return CellLook(
      bold: on('b'),
      italic: on('i'),
      underline: u != null && u.getAttribute('val') != 'none',
      strike: on('strike'),
      font: fc('name')?.getAttribute('val'),
      size: double.tryParse(fc('sz')?.getAttribute('val') ?? ''),
      color: _rgb(fc('color')),
      fill: fill,
      hAlign: al?.getAttribute('horizontal'),
      wrap: al?.getAttribute('wrapText') == '1',
      numFmt: numFmtCode(int.tryParse(x.getAttribute('numFmtId') ?? '0') ?? 0),
      border: hasBorder,
    );
  }

  String numFmtCode(int id) {
    const builtin = {0: 'General', 1: '0', 2: '0.00', 3: '#,##0', 4: '#,##0.00', 9: '0%', 10: '0.00%', 14: 'yyyy/mm/dd'};
    final b = builtin[id];
    if (b != null) return b;
    for (final e in items('numFmts')) {
      if (e.getAttribute('numFmtId') == '$id') return e.getAttribute('formatCode') ?? 'General';
    }
    return 'General';
  }

  /// نسخة من التنسيق [base] بتغيير ما يُعطى فقط. [fill] أو [color] بقيمة '' = إزالة. [border]: all / outer / none / thick.
  int restyle(int base, {bool? bold, bool? italic, bool? underline, bool? strike, String? font, double? size, String? color, String? fill, String? border, String? hAlign, bool? wrap, String? numFmt}) {
    final x = xf(base).copy();
    if (bold != null || italic != null || underline != null || strike != null || font != null || size != null || color != null) {
      final fonts = items('fonts');
      final fid = int.tryParse(x.getAttribute('fontId') ?? '0') ?? 0;
      final old = fid < fonts.length ? fonts[fid] : null;
      XmlElement? oc(String n) => old?.childElements.where((e) => e.localName == n).firstOrNull;
      bool was(String n) => oc(n) != null && (oc(n)!.getAttribute('val') ?? '1') != '0' && oc(n)!.getAttribute('val') != 'none';
      final sb = StringBuffer('<font>');
      if (bold ?? was('b')) sb.write('<b/>');
      if (italic ?? was('i')) sb.write('<i/>');
      if (strike ?? was('strike')) sb.write('<strike/>');
      if (underline ?? was('u')) sb.write('<u/>');
      final sz = size ?? double.tryParse(oc('sz')?.getAttribute('val') ?? '') ?? 11;
      sb.write('<sz val="${sz == sz.roundToDouble() ? sz.round() : sz}"/>');
      if (color != null) {
        if (color.isNotEmpty) sb.write('<color rgb="FF$color"/>');
      } else if (oc('color') != null) {
        sb.write(oc('color')!.toXmlString());
      }
      final name = font ?? oc('name')?.getAttribute('val') ?? 'Arial';
      sb.write('<name val="${xesc(name)}"/>');
      if (font == null) {
        for (final k in const ['family', 'charset', 'scheme']) {
          if (oc(k) != null) sb.write(oc(k)!.toXmlString());
        }
      }
      sb.write('</font>');
      x.setAttribute('fontId', '${add('fonts', sb.toString())}');
      x.setAttribute('applyFont', '1');
    }
    if (fill != null) {
      x.setAttribute('fillId', fill.isEmpty ? '0' : '${add('fills', '<fill><patternFill patternType="solid"><fgColor rgb="FF$fill"/><bgColor indexed="64"/></patternFill></fill>')}');
      x.setAttribute('applyFill', '1');
    }
    if (border != null) {
      String side(String n, String? st) => st == null ? '<$n/>' : '<$n style="$st"><color rgb="FF000000"/></$n>';
      final st = switch (border) { 'thick' => 'medium', 'none' => null, _ => 'thin' };
      x.setAttribute('borderId', '${add('borders', '<border>${side('left', st)}${side('right', st)}${side('top', st)}${side('bottom', st)}<diagonal/></border>')}');
      x.setAttribute('applyBorder', '1');
    }
    if (hAlign != null || wrap != null) {
      final old = x.childElements.where((e) => e.localName == 'alignment').firstOrNull;
      final al = old?.copy() ?? XmlElement(XmlName('alignment'));
      if (hAlign != null) {
        al.removeAttribute('horizontal');
        if (hAlign != 'general') al.setAttribute('horizontal', hAlign);
      }
      if (wrap != null) {
        al.removeAttribute('wrapText');
        if (wrap) al.setAttribute('wrapText', '1');
      }
      x.children.removeWhere((c) => c is XmlElement && c.localName == 'alignment');
      if (al.attributes.isNotEmpty) x.children.insert(0, al);
      x.setAttribute('applyAlignment', '1');
    }
    if (numFmt != null) {
      x.setAttribute('numFmtId', '${numFmtId(numFmt)}');
      x.setAttribute('applyNumberFormat', '1');
    }
    // نفس التنسيق موجود؟
    final xs = items('cellXfs');
    final want = x.toXmlString();
    for (var i = 0; i < xs.length; i++) {
      if (xs[i].toXmlString() == want) return i;
    }
    final l = xs.isEmpty ? null : xs.first.parent as XmlElement?;
    l!.children.add(x);
    l.setAttribute('count', '${l.childElements.length}');
    return l.childElements.length - 1;
  }

  /// تنسيق تفاضلي (للتنسيق الشرطي): تعبئة ولون خط.
  int addDxf(String fill, String fontColor) => add('dxfs', '<dxf><font><color rgb="FF$fontColor"/></font><fill><patternFill patternType="solid"><bgColor rgb="FF$fill"/></patternFill></fill></dxf>');
}

/// قيمة الخلية كما تُعرض حسب تنسيق الرقم.
String formatValue(String text, String fmt) {
  final v = num.tryParse(text);
  if (v == null || fmt == 'General') return text;
  String group(String digits) {
    final neg = digits.startsWith('-');
    final d = neg ? digits.substring(1) : digits;
    final b = StringBuffer();
    for (var i = 0; i < d.length; i++) {
      if (i > 0 && (d.length - i) % 3 == 0) b.write(',');
      b.write(d[i]);
    }
    return neg ? '-$b' : '$b';
  }

  switch (fmt) {
    case '0':
      return v.round().toString();
    case '0.00':
      return v.toStringAsFixed(2);
    case '#,##0':
      return group(v.round().toString());
    case '#,##0.00':
      final s = v.toStringAsFixed(2).split('.');
      return '${group(s[0])}.${s[1]}';
    case '0%':
      return '${(v * 100).round()}%';
    case '0.00%':
      return '${(v * 100).toStringAsFixed(2)}%';
    case 'yyyy/mm/dd':
      if (v < 1 || v > 2958465) return text;
      final d = DateTime.utc(1899, 12, 30).add(Duration(days: v.floor()));
      return '${d.year}/${d.month.toString().padLeft(2, '0')}/${d.day.toString().padLeft(2, '0')}';
  }
  if (fmt.contains('د.ع')) {
    return '${group(v.round().toString())} د.ع';
  }
  return text;
}

/// تنسيقات الأرقام في المحرر.
const numberFormats = <(String, String)>[
  ('General', 'عام'),
  ('0', 'رقم صحيح'),
  ('0.00', 'رقم بمنزلتين'),
  ('#,##0', 'آلاف بفواصل'),
  ('#,##0.00', 'آلاف بفواصل ومنزلتين'),
  ('0%', 'نسبة مئوية'),
  ('0.00%', 'نسبة بمنزلتين'),
  ('yyyy/mm/dd', 'تاريخ'),
  ('#,##0 "د.ع"', 'دينار عراقي'),
];

void _remapAll(XSheet s, int? Function(int) rowMap, int? Function(int) colMap) {
  final old = Map.of(s.rows);
  s.rows.clear();
  for (final e in old.entries) {
    final nr = rowMap(e.key);
    if (nr == null) continue;
    final cells = <int, XCell>{};
    for (final c in e.value.cells.entries) {
      final nc = colMap(c.key);
      if (nc != null) cells[nc] = c.value;
    }
    s.rows[nr] = XRow(e.value.attrs, cells);
  }
  for (final r in s.rows.values) {
    for (final c in r.cells.values) {
      if (c.formula != null) c.formula = remapCols(remapRows(c.formula!, rowMap, s.name), colMap, s.name);
    }
  }
  s.setMerges([for (final m in s.merges) remapSqref(m, rowMap, colMap)].whereType<String>().where((m) => m.contains(':')).toList());
  for (final e in s.doc.rootElement.descendants.whereType<XmlElement>().toList()) {
    for (final a in const ['ref', 'sqref']) {
      final v = e.getAttribute(a);
      if (v == null || const {'mergeCell', 'dimension', 'selection', 'pane'}.contains(e.localName)) continue;
      final n = remapSqref(v, rowMap, colMap);
      if (n != null) e.setAttribute(a, n);
    }
  }
}

/// يدرج [n] صفاً قبل الصف [at] (من 0)، والمعادلات والدمج والتنسيقات الشرطية تتعدل.
void insertRows(XSheet s, int at, int n) => _remapAll(s, (r) => r < at ? r : r + n, (c) => c);

/// يدرج [n] عموداً قبل العمود [at].
void insertCols(XSheet s, int at, int n) {
  _remapAll(s, (r) => r, (c) => c < at ? c : c + n);
  // عرض الأعمدة يتزحزح
  final cols = s.doc.rootElement.childElements.where((e) => e.localName == 'cols').firstOrNull;
  if (cols == null) return;
  for (final c in cols.childElements) {
    final mn = int.tryParse(c.getAttribute('min') ?? '') ?? 0, mx = int.tryParse(c.getAttribute('max') ?? '') ?? 0;
    if (mn > at) c.setAttribute('min', '${mn + n}');
    if (mx > at) c.setAttribute('max', '${mx + n}');
  }
}

/// عرض كل عمود (بعدد الحروف) من عنصر cols.
Map<int, double> columnWidths(XSheet s) {
  final out = <int, double>{};
  final cols = s.doc.rootElement.childElements.where((e) => e.localName == 'cols').firstOrNull;
  if (cols == null) return out;
  for (final c in cols.childElements) {
    final mn = int.tryParse(c.getAttribute('min') ?? '') ?? 0, mx = int.tryParse(c.getAttribute('max') ?? '') ?? 0;
    final w = double.tryParse(c.getAttribute('width') ?? '');
    if (w == null || mn < 1) continue;
    for (var i = mn; i <= mx && i <= 16384 && i - mn < 300; i++) {
      out[i - 1] = w;
    }
  }
  return out;
}

bool rowHidden(XSheet s, int r) => s.rows[r]?.attrs.any((a) => a.name.local == 'hidden' && (a.value == '1' || a.value == 'true')) ?? false;

void _setHidden(XSheet s, int r, bool hide) {
  final row = s.rows[r] ??= XRow([], {});
  row.attrs.removeWhere((a) => a.name.local == 'hidden');
  if (hide) row.attrs.add(XmlAttribute(XmlName('hidden'), '1'));
}

/// تصفية: تُظهر فقط صفوف [r1+1..r2] التي قيمة العمود [col] فيها من [keep]. صف [r1] العناوين.
/// تُكتب مثل إكسل (autoFilter مع filterColumn والصفوف المخفية). يرجع عدد المخفي.
int applyFilter(XSheet s, int r1, int r2, int c1, int c2, int col, Set<String> keep) {
  var hidden = 0;
  final want = {for (final k in keep) normCell(k)};
  for (var r = r1 + 1; r <= r2; r++) {
    final v = normCell(s.text(r, col));
    final show = want.contains(v);
    _setHidden(s, r, !show);
    if (!show) hidden++;
  }
  final af = s.element('autoFilter');
  af.attributes.clear();
  af.children.clear();
  af.setAttribute('ref', rangeRef(r1, c1, r2, c2));
  final fc = XmlElement(XmlName('filterColumn'), [XmlAttribute(XmlName('colId'), '${col - c1}')]);
  final filters = XmlElement(XmlName('filters'));
  // الخلايا الفارغة لها علامتها الخاصة في إكسل (blank)، لا قيمة فارغة
  if (keep.any((k) => k.trim().isEmpty)) filters.setAttribute('blank', '1');
  for (final k in keep) {
    if (k.trim().isNotEmpty) filters.children.add(XmlElement(XmlName('filter'), [XmlAttribute(XmlName('val'), k)]));
  }
  fc.children.add(filters);
  af.children.add(fc);
  return hidden;
}

/// إلغاء التصفية: كل الصفوف ظاهرة، وزر التصفية يبقى بلا شروط.
void clearFilter(XSheet s) {
  for (final r in s.rows.keys.toList()) {
    _setHidden(s, r, false);
  }
  final af = s.doc.rootElement.childElements.where((e) => e.localName == 'autoFilter').firstOrNull;
  af?.children.clear();
}

/// تمييز القيم المكررة في [ref] بتنسيق شرطي (يتحدث تلقائياً في إكسل). يرجع عدد الخلايا المكررة الآن.
int highlightDuplicates(XSheet s, XStyles st, String ref, {String fill = 'FFC7CE', String font = '9C0006'}) {
  final dxf = st.addDxf(fill, font);
  final root = s.doc.rootElement;
  var prio = 1;
  for (final r in root.descendants.whereType<XmlElement>().where((e) => e.localName == 'cfRule')) {
    final p = int.tryParse(r.getAttribute('priority') ?? '') ?? 0;
    if (p >= prio) prio = p + 1;
  }
  final cf = XmlElement(XmlName('conditionalFormatting'), [XmlAttribute(XmlName('sqref'), ref)], [
    XmlElement(XmlName('cfRule'), [XmlAttribute(XmlName('type'), 'duplicateValues'), XmlAttribute(XmlName('dxfId'), '$dxf'), XmlAttribute(XmlName('priority'), '$prio')]),
  ]);
  // بعد آخر conditionalFormatting أو بمكانه حسب المخطط
  final last = root.childElements.where((e) => e.localName == 'conditionalFormatting').lastOrNull;
  if (last != null) {
    root.children.insert(root.children.indexOf(last) + 1, cf);
  } else {
    final rank = worksheetOrder.indexOf('conditionalFormatting');
    var at = root.children.length;
    for (var i = 0; i < root.children.length; i++) {
      final c = root.children[i];
      if (c is XmlElement && worksheetOrder.indexOf(c.localName) > rank) {
        at = i;
        break;
      }
    }
    root.children.insert(at, cf);
  }
  return duplicateCells(s).length;
}

/// يزيل قواعد تمييز المكرر.
void clearDuplicateRules(XSheet s) {
  final root = s.doc.rootElement;
  for (final cf in root.childElements.where((e) => e.localName == 'conditionalFormatting').toList()) {
    cf.children.removeWhere((c) => c is XmlElement && c.localName == 'cfRule' && c.getAttribute('type') == 'duplicateValues');
    if (cf.childElements.isEmpty) root.children.remove(cf);
  }
}

/// الخلايا المكررة حسب قواعد duplicateValues في الورقة: (صف، عمود).
Set<(int, int)> duplicateCells(XSheet s) {
  final out = <(int, int)>{};
  for (final cf in s.doc.rootElement.childElements.where((e) => e.localName == 'conditionalFormatting')) {
    if (!cf.childElements.any((r) => r.localName == 'cfRule' && r.getAttribute('type') == 'duplicateValues')) continue;
    final cells = <(int, int, String)>[];
    for (final part in (cf.getAttribute('sqref') ?? '').split(' ')) {
      final r = parseRange(part);
      if (r == null) continue;
      for (var y = r.$1; y <= r.$3 && y <= s.maxRow; y++) {
        for (var x = r.$2; x <= r.$4 && x <= s.maxCol; x++) {
          final v = normCell(s.text(y, x));
          if (v.isNotEmpty) cells.add((y, x, v));
        }
      }
    }
    final count = <String, int>{};
    for (final c in cells) {
      count[c.$3] = (count[c.$3] ?? 0) + 1;
    }
    for (final c in cells) {
      if (count[c.$3]! > 1) out.add((c.$1, c.$2));
    }
  }
  return out;
}
