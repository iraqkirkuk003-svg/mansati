import 'dart:math' as math;

import 'package:xml/xml.dart';

import 'excel_ops.dart' show normCell;
import 'formula_refs.dart';
import 'number_format.dart';
import 'xlsx_pkg.dart';
import 'xlsx_styles.dart';

/// أدوات محرر إكسل: شكل الخلية (الخط واللون والتعبئة والحدود والمحاذاة وتنسيق الرقم)، إدراج الصفوف والأعمدة،
/// التصفية، وتمييز الخلايا المكررة (تنسيق شرطي حقيقي مثل إكسل).

/// ضلع من حدود الخلية: نمطه في إكسل (thin / medium / thick / dashed / dotted / double…) ولونه RRGGBB.
typedef XSide = (String style, String color);

class CellLook {
  const CellLook({
    this.bold = false,
    this.italic = false,
    this.underline = false,
    this.doubleUnderline = false,
    this.strike = false,
    this.script,
    this.font,
    this.size,
    this.color,
    this.fill,
    this.hAlign,
    this.vAlign,
    this.indent = 0,
    this.rotation = 0,
    this.wrap = false,
    this.shrink = false,
    this.locked = true,
    this.numFmt = 'General',
    this.start,
    this.end,
    this.top,
    this.bottom,
  });
  final bool bold, italic, underline, doubleUnderline, strike, wrap, shrink, locked;

  /// superscript / subscript أو null.
  final String? script;
  final String? font;
  final double? size;

  /// RRGGBB.
  final String? color, fill;

  /// left / center / right، أو null (عام). والعمودي: top / center، أو null (أسفل كما في إكسل).
  final String? hAlign, vAlign;
  final int indent, rotation;
  final String numFmt;

  /// حدود البداية (جهة العمود السابق) والنهاية والأعلى والأسفل.
  final XSide? start, end, top, bottom;
  bool get border => start != null || end != null || top != null || bottom != null;
}

/// ألوان إكسل القديمة المرقّمة (indexed 0..63).
const _indexed = [
  '000000', 'FFFFFF', 'FF0000', '00FF00', '0000FF', 'FFFF00', 'FF00FF', '00FFFF', '000000', 'FFFFFF', 'FF0000', '00FF00', '0000FF', 'FFFF00', 'FF00FF', '00FFFF', //
  '800000', '008000', '000080', '808000', '800080', '008080', 'C0C0C0', '808080', '9999FF', '993366', 'FFFFCC', 'CCFFFF', '660066', 'FF8080', '0066CC', 'CCCCFF', //
  '000080', 'FF00FF', 'FFFF00', '00FFFF', '800080', '800000', '008080', '0000FF', '00CCFF', 'CCFFFF', 'CCFFCC', 'FFFF99', '99CCFF', 'FF99CC', 'CC99FF', 'FFCC99', //
  '3366FF', '33CCCC', '99CC00', 'FFCC00', 'FF9900', 'FF6600', '666699', '969696', '003366', '339966', '003300', '333300', '993300', '993366', '333399', '333333', //
];

String _tint(String hex, double t) {
  if (t == 0) return hex;
  // كما في إكسل: السطوع بنظام HSL
  final r = int.parse(hex.substring(0, 2), radix: 16) / 255, g = int.parse(hex.substring(2, 4), radix: 16) / 255, b = int.parse(hex.substring(4), radix: 16) / 255;
  final mx = math.max(r, math.max(g, b)), mn = math.min(r, math.min(g, b));
  var l = (mx + mn) / 2;
  final d = mx - mn;
  final s = d == 0 ? 0.0 : d / (1 - (2 * l - 1).abs());
  final h = d == 0 ? 0.0 : (mx == r ? ((g - b) / d) % 6 : (mx == g ? (b - r) / d + 2 : (r - g) / d + 4));
  l = t < 0 ? l * (1 + t) : l * (1 - t) + t;
  final c = (1 - (2 * l - 1).abs()) * s, x = c * (1 - (h % 2 - 1).abs()), m = l - c / 2;
  final (r2, g2, b2) = switch (h.floor()) { 0 => (c, x, 0.0), 1 => (x, c, 0.0), 2 => (0.0, c, x), 3 => (0.0, x, c), 4 => (x, 0.0, c), _ => (c, 0.0, x) };
  return [for (final v in [r2, g2, b2]) ((v + m) * 255).round().clamp(0, 255).toRadixString(16).padLeft(2, '0')].join().toUpperCase();
}

/// ألوان سمة المصنف (theme) بترتيب إكسل: فاتح1، داكن1، فاتح2، داكن2، ثم ألوان التمييز الستة والروابط.
List<String> themeColors(XlsxPkg pkg) {
  const def = ['FFFFFF', '000000', 'E7E6E6', '44546A', '4472C4', 'ED7D31', 'A5A5A5', 'FFC000', '5B9BD5', '70AD47', '0563C1', '954F72'];
  final p = pkg.parts.keys.where((k) => RegExp(r'^xl/theme/theme\d*\.xml$').hasMatch(k)).firstOrNull;
  if (p == null) return def;
  final scheme = pkg.xml(p)!.descendants.whereType<XmlElement>().where((e) => e.localName == 'clrScheme').firstOrNull;
  if (scheme == null) return def;
  String? one(String n) {
    final c = scheme.childElements.where((e) => e.localName == n).firstOrNull?.childElements.firstOrNull;
    final v = c?.getAttribute('lastClr') ?? c?.getAttribute('val');
    return v != null && RegExp(r'^[0-9A-Fa-f]{6}$').hasMatch(v) ? v.toUpperCase() : null;
  }

  const names = ['lt1', 'dk1', 'lt2', 'dk2', 'accent1', 'accent2', 'accent3', 'accent4', 'accent5', 'accent6', 'hlink', 'folHlink'];
  return [for (final (i, n) in names.indexed) one(n) ?? def[i]];
}

extension XStylesEdit on XStyles {
  /// لون RRGGBB من عنصر لون إكسل: مباشر، أو من ألوان السمة بدرجتها، أو من الألوان المرقّمة.
  String? colorOf(XmlElement? e) {
    if (e == null) return null;
    final tint = double.tryParse(e.getAttribute('tint') ?? '') ?? 0;
    final v = e.getAttribute('rgb');
    if (v != null && v.length >= 6) return _tint(v.substring(v.length - 6).toUpperCase(), tint);
    final t = int.tryParse(e.getAttribute('theme') ?? '');
    if (t != null) {
      final cs = theme;
      return t < cs.length ? _tint(cs[t], tint) : null;
    }
    final i = int.tryParse(e.getAttribute('indexed') ?? '');
    return i != null && i < _indexed.length ? _tint(_indexed[i], tint) : null;
  }

  /// شكل التنسيق رقم [xfi] (للعرض في المحرر).
  CellLook look(int xfi) {
    final x = xf(xfi);
    final fonts = items('fonts');
    final fid = int.tryParse(x.getAttribute('fontId') ?? '0') ?? 0;
    final f = fid < fonts.length ? fonts[fid] : null;
    XmlElement? kid(XmlElement? e, String n) => e?.childElements.where((c) => c.localName == n).firstOrNull;
    XmlElement? fc(String n) => kid(f, n);
    bool on(String n) {
      final e = fc(n);
      if (e == null) return false;
      final v = e.getAttribute('val');
      return v == null || v == '1' || v == 'true';
    }

    final fills = items('fills');
    final flid = int.tryParse(x.getAttribute('fillId') ?? '0') ?? 0;
    final pf = kid(flid < fills.length ? fills[flid] : null, 'patternFill');
    String? fill;
    if (pf != null && pf.getAttribute('patternType') == 'solid') fill = colorOf(kid(pf, 'fgColor'));
    final al = kid(x, 'alignment');
    final borders = items('borders');
    final bid = int.tryParse(x.getAttribute('borderId') ?? '0') ?? 0;
    final b = bid < borders.length ? borders[bid] : null;
    XSide? side(String n, [String? alt]) {
      final e = kid(b, n) ?? (alt == null ? null : kid(b, alt));
      final s = e?.getAttribute('style');
      return s == null || s == 'none' ? null : (s, colorOf(kid(e, 'color')) ?? '000000');
    }

    final u = fc('u');
    final fontColor = fc('color');
    var color = colorOf(fontColor);
    // لون النص الأساسي للسمة = تلقائي (أسود)
    if (color == '000000' && fontColor?.getAttribute('rgb') == null) color = null;
    final v = al?.getAttribute('vertical');
    return CellLook(
      bold: on('b'),
      italic: on('i'),
      underline: u != null && u.getAttribute('val') != 'none',
      doubleUnderline: (u?.getAttribute('val') ?? '').startsWith('double'),
      strike: on('strike'),
      script: switch (fc('vertAlign')?.getAttribute('val')) { 'superscript' => 'superscript', 'subscript' => 'subscript', _ => null },
      font: fc('name')?.getAttribute('val'),
      size: double.tryParse(fc('sz')?.getAttribute('val') ?? ''),
      color: color,
      fill: fill,
      hAlign: al?.getAttribute('horizontal'),
      vAlign: v == 'bottom' ? null : v,
      indent: int.tryParse(al?.getAttribute('indent') ?? '') ?? 0,
      rotation: int.tryParse(al?.getAttribute('textRotation') ?? '') ?? 0,
      wrap: al?.getAttribute('wrapText') == '1' || al?.getAttribute('wrapText') == 'true',
      shrink: al?.getAttribute('shrinkToFit') == '1',
      locked: !const {'0', 'false'}.contains(kid(x, 'protection')?.getAttribute('locked')),
      numFmt: numFmtCode(int.tryParse(x.getAttribute('numFmtId') ?? '0') ?? 0),
      start: side('left', 'start'),
      end: side('right', 'end'),
      top: side('top'),
      bottom: side('bottom'),
    );
  }

  String numFmtCode(int id) {
    // تنسيقات إكسل المدمجة (التواريخ بترتيب منطقتنا)
    const builtin = {
      0: 'General', 1: '0', 2: '0.00', 3: '#,##0', 4: '#,##0.00', 5: r'"$"#,##0;\-"$"#,##0', 6: r'"$"#,##0;[Red]\-"$"#,##0', 7: r'"$"#,##0.00;\-"$"#,##0.00', 8: r'"$"#,##0.00;[Red]\-"$"#,##0.00', //
      9: '0%', 10: '0.00%', 11: '0.00E+00', 12: '# ?/?', 13: '# ??/??', 14: 'yyyy/mm/dd', 15: 'd-mmm-yy', 16: 'd-mmm', 17: 'mmm-yy', 18: 'h:mm AM/PM', 19: 'h:mm:ss AM/PM', 20: 'h:mm', 21: 'h:mm:ss', 22: 'yyyy/mm/dd h:mm', //
      37: r'#,##0;\-#,##0', 38: r'#,##0;[Red]\-#,##0', 39: r'#,##0.00;\-#,##0.00', 40: r'#,##0.00;[Red]\-#,##0.00', 41: '#,##0;-#,##0;"-"', 42: r'"$"#,##0;-"$"#,##0;"-"', 43: '#,##0.00;-#,##0.00;"-"', 44: r'"$"#,##0.00;-"$"#,##0.00;"-"', //
      45: 'mm:ss', 46: '[h]:mm:ss', 47: 'mm:ss.0', 48: '##0.0E+0', 49: '@',
    };
    // تنسيق بنفس الرقم في الملف أهم من المدمج
    for (final e in items('numFmts')) {
      if (e.getAttribute('numFmtId') == '$id') return e.getAttribute('formatCode') ?? 'General';
    }
    return builtin[id] ?? 'General';
  }

  /// نسخة من التنسيق [base] بتغيير ما يُعطى فقط. [fill] أو [color] أو [script] أو [vAlign] بقيمة '' = إزالة.
  /// [border]: all / thick / none لكل الأضلاع، أو [sides] لأضلاع بعينها (start/end/top/bottom، وnull = إزالة الضلع).
  int restyle(int base,
      {bool? bold,
      bool? italic,
      bool? underline,
      bool? doubleUnderline,
      bool? strike,
      String? script,
      String? font,
      double? size,
      String? color,
      String? fill,
      String? border,
      Map<String, XSide?>? sides,
      String? hAlign,
      String? vAlign,
      int? indent,
      int? rotation,
      bool? wrap,
      bool? shrink,
      bool? locked,
      String? numFmt}) {
    final x = xf(base).copy();
    XmlElement? kid(XmlElement? e, String n) => e?.childElements.where((c) => c.localName == n).firstOrNull;
    if (bold != null || italic != null || underline != null || doubleUnderline != null || strike != null || script != null || font != null || size != null || color != null) {
      final fonts = items('fonts');
      final fid = int.tryParse(x.getAttribute('fontId') ?? '0') ?? 0;
      final old = fid < fonts.length ? fonts[fid] : null;
      final parts = <String, String>{for (final e in old?.childElements ?? const <XmlElement>[]) e.localName: e.toXmlString()};
      void flag(String n, bool? v) {
        if (v == null) return;
        v ? parts[n] = '<$n/>' : parts.remove(n);
      }

      flag('b', bold);
      flag('i', italic);
      flag('strike', strike);
      flag('u', underline);
      if (doubleUnderline != null) doubleUnderline ? parts['u'] = '<u val="double"/>' : parts.remove('u');
      if (script != null) script.isEmpty ? parts.remove('vertAlign') : parts['vertAlign'] = '<vertAlign val="$script"/>';
      if (size != null || !parts.containsKey('sz')) parts['sz'] = '<sz val="${numText(size ?? 11)}"/>';
      if (color != null) color.isEmpty ? parts.remove('color') : parts['color'] = '<color rgb="FF$color"/>';
      if (font != null || !parts.containsKey('name')) {
        parts['name'] = '<name val="${xesc(font ?? 'Arial')}"/>';
        // خط السمة يتجاهل الاسم المكتوب
        for (final k in const ['family', 'charset', 'scheme']) {
          parts.remove(k);
        }
      }
      const order = ['b', 'i', 'strike', 'condense', 'extend', 'outline', 'shadow', 'u', 'vertAlign', 'sz', 'color', 'name', 'family', 'charset', 'scheme'];
      x.setAttribute('fontId', '${add('fonts', '<font>${[for (final k in order) parts[k] ?? ''].join()}</font>')}');
      x.setAttribute('applyFont', '1');
    }
    if (fill != null) {
      x.setAttribute('fillId', fill.isEmpty ? '0' : '${add('fills', '<fill><patternFill patternType="solid"><fgColor rgb="FF$fill"/><bgColor indexed="64"/></patternFill></fill>')}');
      x.setAttribute('applyFill', '1');
    }
    if (border != null || sides != null) {
      final all = border == null || border == 'none' ? null : (border == 'thick' ? 'medium' : 'thin', '000000');
      final bs = items('borders');
      final bid = int.tryParse(x.getAttribute('borderId') ?? '0') ?? 0;
      final old = bid < bs.length ? bs[bid] : null;
      String side(String n, String key) {
        final XSide? s;
        if (border != null) {
          s = all;
        } else if (sides!.containsKey(key)) {
          s = sides[key];
        } else {
          return (kid(old, n) ?? (n == 'left' || n == 'right' ? kid(old, key) : null))?.toXmlString().replaceAll(RegExp('(?<=^<|</)$key(?=[ />])'), n) ?? '<$n/>';
        }
        return s == null ? '<$n/>' : '<$n style="${s.$1}"><color rgb="FF${s.$2}"/></$n>';
      }

      x.setAttribute('borderId', '${add('borders', '<border>${side('left', 'start')}${side('right', 'end')}${side('top', 'top')}${side('bottom', 'bottom')}${border != null ? '<diagonal/>' : kid(old, 'diagonal')?.toXmlString() ?? '<diagonal/>'}</border>')}');
      x.setAttribute('applyBorder', '1');
    }
    if (hAlign != null || vAlign != null || indent != null || rotation != null || wrap != null || shrink != null) {
      final al = kid(x, 'alignment')?.copy() ?? XmlElement(XmlName('alignment'));
      void put(String n, String? v) {
        al.removeAttribute(n);
        if (v != null) al.setAttribute(n, v);
      }

      if (hAlign != null) put('horizontal', hAlign == 'general' ? null : hAlign);
      if (vAlign != null) put('vertical', vAlign.isEmpty || vAlign == 'bottom' ? null : vAlign);
      if (indent != null) {
        put('indent', indent <= 0 ? null : '${indent.clamp(0, 250)}');
        // المسافة البادئة لا تعمل مع المحاذاة العامة
        if (indent > 0 && !const {'left', 'right', 'distributed'}.contains(al.getAttribute('horizontal'))) put('horizontal', 'right');
      }
      if (rotation != null) put('textRotation', rotation == 0 ? null : '$rotation');
      if (wrap != null) {
        put('wrapText', wrap ? '1' : null);
        if (wrap) put('shrinkToFit', null);
      }
      if (shrink != null) {
        put('shrinkToFit', shrink ? '1' : null);
        if (shrink) put('wrapText', null);
      }
      x.children.removeWhere((c) => c is XmlElement && c.localName == 'alignment');
      if (al.attributes.isNotEmpty) x.children.insert(0, al);
      x.setAttribute('applyAlignment', '1');
    }
    if (locked != null) {
      final pr = kid(x, 'protection')?.copy() ?? XmlElement(XmlName('protection'));
      pr.removeAttribute('locked');
      if (!locked) pr.setAttribute('locked', '0');
      x.children.removeWhere((c) => c is XmlElement && c.localName == 'protection');
      if (pr.attributes.isNotEmpty) {
        final a = kid(x, 'alignment');
        x.children.insert(a == null ? 0 : x.children.indexOf(a) + 1, pr);
      }
      x.setAttribute('applyProtection', '1');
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

/// قيمة الخلية كما تُعرض حسب تنسيق الرقم (نفس قواعد إكسل: التواريخ والعملات والكسور والأقسام الموجبة والسالبة).
String formatValue(String text, String fmt) {
  if (fmt == '@') return text;
  final v = num.tryParse(text);
  if (v == null) return text;
  return formatNumber(v, fmt) ?? '########';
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
  ('dd/mm/yyyy', 'تاريخ (يوم/شهر/سنة)'),
  (r'[$-2801]dddd d mmmm yyyy', 'تاريخ طويل'),
  ('h:mm AM/PM', 'وقت'),
  ('#,##0 "د.ع"', 'دينار عراقي'),
  (r'[$$-409]#,##0.00', 'دولار'),
  ('#,##0;[Red]-#,##0', 'السالب بالأحمر'),
  ('# ?/?', 'كسر'),
  ('0.00E+00', 'علمي'),
  ('@', 'نص'),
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
