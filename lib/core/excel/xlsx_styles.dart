import 'package:xml/xml.dart';

import 'xlsx_edit.dart' show themeColors;
import 'xlsx_pkg.dart';

/// تعديل تنسيقات إكسل (styles.xml): خط عريض، تعبئة، حدود، ونسخ تنسيق خلية مع تغيير جزء منه.
class XStyles {
  XStyles(this.pkg) {
    var d = pkg.xml(pkg.stylesPath);
    if (d == null) {
      d = XmlDocument.parse('<?xml version="1.0" encoding="UTF-8" standalone="yes"?><styleSheet xmlns="${XlsxPkg.ns}">'
          '<fonts count="1"><font><sz val="11"/><name val="Arial"/></font></fonts><fills count="2"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill></fills>'
          '<borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders><cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>'
          '<cellXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/></cellXfs></styleSheet>');
      pkg.setXml(pkg.stylesPath, d);
    }
    doc = d;
  }
  final XlsxPkg pkg;
  late final XmlDocument doc;
  final _cache = <String, int>{};

  /// ألوان سمة المصنف (تُقرأ مرة واحدة).
  late final List<String> theme = themeColors(pkg);

  XmlElement _list(String local) {
    final root = doc.rootElement;
    final have = root.childElements.where((e) => e.localName == local).firstOrNull;
    if (have != null) return have;
    const order = ['numFmts', 'fonts', 'fills', 'borders', 'cellStyleXfs', 'cellXfs', 'cellStyles', 'dxfs', 'tableStyles', 'colors', 'extLst'];
    final e = XmlElement(XmlName(local), [XmlAttribute(XmlName('count'), '0')]);
    var at = root.children.length;
    for (var i = 0; i < root.children.length; i++) {
      final c = root.children[i];
      if (c is XmlElement && order.indexOf(c.localName) > order.indexOf(local)) {
        at = i;
        break;
      }
    }
    root.children.insert(at, e);
    return e;
  }

  List<XmlElement> items(String list) => _list(list).childElements.toList();

  /// يضيف عنصراً للقائمة (أو يرجع رقم مثيله الموجود).
  int add(String list, String xml) {
    final l = _list(list);
    final e = XmlDocument.parse(xml).rootElement;
    final s = e.toXmlString();
    final kids = l.childElements.toList();
    for (var i = 0; i < kids.length; i++) {
      if (kids[i].toXmlString() == s) return i;
    }
    l.children.add(e.copy());
    l.setAttribute('count', '${kids.length + 1}');
    return kids.length;
  }

  XmlElement xf(int i) {
    final xs = items('cellXfs');
    if (xs.isEmpty) {
      add('cellXfs', '<xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>');
      return items('cellXfs').first;
    }
    return i >= 0 && i < xs.length ? xs[i] : xs.first;
  }

  /// نسخة من تنسيق [base] مع تغيير الخط/التعبئة/الحدود/المحاذاة. ترجع رقم التنسيق الجديد.
  int derive(int base, {bool? bold, int? fillRgb, bool? borders, bool? center, int? fontColor, String? numFmt}) {
    final key = '$base|$bold|$fillRgb|$borders|$center|$fontColor|$numFmt';
    final hit = _cache[key];
    if (hit != null) return hit;
    final x = xf(base).copy();
    if (bold != null || fontColor != null) {
      final fonts = items('fonts');
      final fid = int.tryParse(x.getAttribute('fontId') ?? '0') ?? 0;
      final f = (fid < fonts.length ? fonts[fid] : (fonts.isEmpty ? XmlDocument.parse('<font><sz val="11"/></font>').rootElement : fonts.first)).copy();
      if (bold != null) {
        f.children.removeWhere((c) => c is XmlElement && c.localName == 'b');
        if (bold) f.children.insert(0, XmlElement(XmlName('b')));
      }
      if (fontColor != null) {
        f.children.removeWhere((c) => c is XmlElement && c.localName == 'color');
        // اللون بعد b/i/strike... وقبل sz: نضعه قبل sz إن وجد
        final sz = f.childElements.where((c) => c.localName == 'sz').firstOrNull;
        final col = XmlElement(XmlName('color'), [XmlAttribute(XmlName('rgb'), 'FF${(fontColor & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}')]);
        if (sz == null) {
          f.children.add(col);
        } else {
          f.children.insert(f.children.indexOf(sz) + 1, col);
        }
      }
      x.setAttribute('fontId', '${add('fonts', f.toXmlString())}');
      x.setAttribute('applyFont', '1');
    }
    if (fillRgb != null) {
      final rgb = (fillRgb & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase();
      x.setAttribute('fillId', '${add('fills', '<fill><patternFill patternType="solid"><fgColor rgb="FF$rgb"/><bgColor indexed="64"/></patternFill></fill>')}');
      x.setAttribute('applyFill', '1');
    }
    if (borders != null) {
      x.setAttribute(
          'borderId',
          '${add('borders', borders ? '<border><left style="thin"><color rgb="FF808080"/></left><right style="thin"><color rgb="FF808080"/></right><top style="thin"><color rgb="FF808080"/></top><bottom style="thin"><color rgb="FF808080"/></bottom><diagonal/></border>' : '<border><left/><right/><top/><bottom/><diagonal/></border>')}');
      x.setAttribute('applyBorder', '1');
    }
    if (center != null) {
      x.children.removeWhere((c) => c is XmlElement && c.localName == 'alignment');
      if (center) {
        x.children.insert(0, XmlElement(XmlName('alignment'), [XmlAttribute(XmlName('horizontal'), 'center'), XmlAttribute(XmlName('vertical'), 'center'), XmlAttribute(XmlName('wrapText'), '1')]));
      }
      x.setAttribute('applyAlignment', '1');
    }
    if (numFmt != null) {
      x.setAttribute('numFmtId', '${numFmtId(numFmt)}');
      x.setAttribute('applyNumberFormat', '1');
    }
    final l = _list('cellXfs');
    l.children.add(x);
    final n = l.childElements.length;
    l.setAttribute('count', '$n');
    return _cache[key] = n - 1;
  }

  /// رقم تنسيق رقم (المدمجة مثل 0 و2 و4 و14، وغيرها يُضاف).
  int numFmtId(String code) {
    const builtin = {'General': 0, '0': 1, '0.00': 2, '#,##0': 3, '#,##0.00': 4, '0%': 9, '0.00%': 10, 'yyyy/mm/dd': 14};
    final b = builtin[code];
    if (b != null && code != 'yyyy/mm/dd') return b;
    final l = _list('numFmts');
    for (final n in l.childElements) {
      if (n.getAttribute('formatCode') == code) return int.parse(n.getAttribute('numFmtId')!);
    }
    var id = 164;
    for (final n in l.childElements) {
      final v = int.tryParse(n.getAttribute('numFmtId') ?? '') ?? 0;
      if (v >= id) id = v + 1;
    }
    l.children.add(XmlElement(XmlName('numFmt'), [XmlAttribute(XmlName('numFmtId'), '$id'), XmlAttribute(XmlName('formatCode'), code)]));
    l.setAttribute('count', '${l.childElements.length}');
    return id;
  }

  /// ينقل تنسيق [srcXf] من ملف آخر إلى هذا الملف ويرجع رقمه هنا.
  int import(XStyles src, int srcXf) {
    final key = 'imp|${identityHashCode(src)}|$srcXf';
    final hit = _cache[key];
    if (hit != null) return hit;
    final x = src.xf(srcXf).copy();
    // خصائص ببادئة (x14ac:...) قد لا تكون معرّفة في هذا الملف: تُترك
    String clean(XmlElement e) {
      final c = e.copy();
      for (final n in [c, ...c.descendants.whereType<XmlElement>()]) {
        n.attributes.removeWhere((a) => a.name.prefix != null && a.name.prefix != 'xml');
      }
      return c.toXmlString();
    }

    String pick(String list, String attr) {
      final i = int.tryParse(x.getAttribute(attr) ?? '0') ?? 0;
      final it = src.items(list);
      return i < it.length ? clean(it[i]) : '';
    }

    x.attributes.removeWhere((a) => a.name.prefix != null);

    for (final (list, a) in const [('fonts', 'fontId'), ('fills', 'fillId'), ('borders', 'borderId')]) {
      final xml = pick(list, a);
      if (xml.isNotEmpty) x.setAttribute(a, '${add(list, xml)}');
    }
    final nf = int.tryParse(x.getAttribute('numFmtId') ?? '0') ?? 0;
    if (nf >= 164) {
      final code = src.items('numFmts').where((n) => n.getAttribute('numFmtId') == '$nf').map((n) => n.getAttribute('formatCode')).firstOrNull;
      x.setAttribute('numFmtId', code == null ? '0' : '${numFmtId(code)}');
    }
    x.setAttribute('xfId', '0');
    final l = _list('cellXfs');
    final s = x.toXmlString();
    final kids = l.childElements.toList();
    for (var i = 0; i < kids.length; i++) {
      if (kids[i].toXmlString() == s) return _cache[key] = i;
    }
    l.children.add(x);
    l.setAttribute('count', '${kids.length + 1}');
    return _cache[key] = kids.length;
  }
}
