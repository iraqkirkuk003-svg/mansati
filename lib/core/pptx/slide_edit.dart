import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:xml/xml.dart';

import '../excel/excel_chart.dart' show ChartKind;
import '../word/docx_pkg.dart';
import '../word/word_export.dart' show chartXml;
import 'pptx_pkg.dart';
import 'slide_model.dart';

/// تعديل الشرائح على ملفها مباشرة: النص بتنسيقه، والأشكال وترتيبها، والصور والجداول والرسوم، والتصميم والانتقالات والحركات.

const _rel = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships';
const _rPrOrder = ['ln', 'noFill', 'solidFill', 'gradFill', 'blipFill', 'pattFill', 'grpFill', 'effectLst', 'effectDag', 'highlight', 'uLnTx', 'uLn', 'uFillTx', 'uFill', 'latin', 'ea', 'cs', 'sym', 'hlinkClick', 'hlinkMouseOver', 'rtl', 'extLst'];
const _pPrOrder = ['lnSpc', 'spcBef', 'spcAft', 'buClrTx', 'buClr', 'buSzTx', 'buSzPct', 'buSzPts', 'buFontTx', 'buFont', 'buNone', 'buAutoNum', 'buChar', 'buBlip', 'tabLst', 'defRPr', 'extLst'];
const _spPrOrder = ['xfrm', 'custGeom', 'prstGeom', 'noFill', 'solidFill', 'gradFill', 'blipFill', 'pattFill', 'grpFill', 'ln', 'effectLst', 'effectDag', 'scene3d', 'sp3d', 'extLst'];
const _fills = {'noFill', 'solidFill', 'gradFill', 'blipFill', 'pattFill', 'grpFill'};

void _dropNames(XmlElement e, Set<String> n) => e.children.removeWhere((c) => c is XmlElement && n.contains(c.localName));
void _attr(XmlElement e, String n, String? v) => v == null ? e.removeAttribute(n) : e.setAttribute(n, v);

// ───────────── نص الشكل ─────────────

/// حرف مكان حقل (رقم الشريحة، التاريخ).
const fieldChar = '\uFFFC';

class _R {
  _R(this.text, this.rPr, [this.fld]);
  String text;
  XmlElement? rPr;

  /// عنصر الحقل كما هو.
  final XmlElement? fld;
}

class _P {
  _P(this.pPr, this.runs, this.end);
  XmlElement? pPr;
  List<_R> runs;
  XmlElement? end;
}

List<_P> _read(XmlElement body) => [
      for (final p in body.childElements.where((e) => e.localName == 'p'))
        _P(
          child(p, 'pPr')?.copy(),
          [
            for (final r in p.childElements)
              if (r.localName == 'r') _R(child(r, 't')?.innerText ?? '', child(r, 'rPr')?.copy()) else if (r.localName == 'br') _R('\u2028', child(r, 'rPr')?.copy()) else if (r.localName == 'fld') _R(fieldChar, child(r, 'rPr')?.copy(), r.copy()),
          ],
          child(p, 'endParaRPr')?.copy(),
        ),
    ];

XmlElement _named(XmlElement e, String name) => XmlElement(XmlName.fromString(name), [for (final a in e.attributes) a.copy()], [for (final c in e.children) c.copy()]);

void _write(XmlElement body, List<_P> ps) {
  body.children.removeWhere((e) => e is XmlElement && e.localName == 'p');
  for (final p in ps.isEmpty ? [_P(null, [], null)] : ps) {
    final e = pEl('<a:p/>');
    if (p.pPr != null) e.children.add(p.pPr!.copy());
    for (final r in p.runs) {
      if (r.fld != null) {
        final f = r.fld!.copy();
        f.children.removeWhere((c) => c is XmlElement && c.localName == 'rPr');
        if (r.rPr != null) f.children.insert(0, _named(r.rPr!, 'a:rPr'));
        e.children.add(f);
        continue;
      }
      for (final m in RegExp('\u2028|[^\u2028]+').allMatches(r.text)) {
        final br = m[0] == '\u2028', x = pEl(br ? '<a:br/>' : '<a:r><a:t/></a:r>');
        if (r.rPr != null) x.children.insert(0, _named(r.rPr!, 'a:rPr'));
        if (!br) child(x, 't')!.innerText = m[0]!;
        e.children.add(x);
      }
    }
    final last = p.runs.lastOrNull?.rPr;
    final end = p.end ?? (last == null ? null : _named(last, 'a:endParaRPr'));
    if (end != null) {
      _dropNames(end, {'hlinkClick'});
      e.children.add(end.copy());
    }
    body.children.add(e);
  }
}

String bodyText(XmlElement body) => [for (final p in _read(body)) [for (final r in p.runs) r.text].join()].join('\n');

/// يقسم التشغيلات عند [a] و[b] (مواضع في [bodyText]) ويمرّر كل تشغيل داخلها إلى [f].
void _each(List<_P> ps, int a, int b, void Function(_P p, _R r) f) {
  var pos = 0;
  for (final p in ps) {
    final out = <_R>[];
    for (final r in p.runs) {
      final x = pos, y = pos + r.text.length;
      pos = y;
      if (y <= a || x >= b) {
        out.add(r);
        continue;
      }
      if (r.fld != null) {
        f(p, r);
        out.add(r);
        continue;
      }
      final i = math.max(0, a - x), j = math.min(r.text.length, b - x);
      if (i > 0) out.add(_R(r.text.substring(0, i), r.rPr?.copy()));
      final mid = _R(r.text.substring(i, j), r.rPr?.copy());
      f(p, mid);
      out.add(mid);
      if (j < r.text.length) out.add(_R(r.text.substring(j), r.rPr?.copy()));
    }
    p.runs = out;
    pos++; // فاصل الفقرات
  }
}

/// يطبّق تغيير نص الشكل إلى [now]: الجديد يأخذ تنسيق ما قبله (أو [typing])، وكل ما لم يتغير يبقى بتنسيقه.
void replaceBodyText(XmlElement body, String now, {XmlElement? typing}) {
  final old = bodyText(body);
  if (old == now) return;
  var pre = 0;
  while (pre < old.length && pre < now.length && old.codeUnitAt(pre) == now.codeUnitAt(pre)) {
    pre++;
  }
  var suf = 0;
  while (suf < old.length - pre && suf < now.length - pre && old.codeUnitAt(old.length - 1 - suf) == now.codeUnitAt(now.length - 1 - suf)) {
    suf++;
  }
  final ps = _read(body);
  if (ps.isEmpty) ps.add(_P(null, [], null));
  final delA = pre, delB = old.length - suf, ins = now.substring(pre, now.length - suf).replaceAll(fieldChar, '');
  // تنسيق مكان الكتابة
  XmlElement? style;
  var at = 0, pi = 0, pos = 0;
  for (final (i, p) in ps.indexed) {
    final len = p.runs.fold(0, (a, r) => a + r.text.length);
    if (pre <= pos + len) {
      pi = i;
      at = pre - pos;
      break;
    }
    pos += len + 1;
  }
  var x = 0;
  for (final r in ps[pi].runs) {
    if (x < at || style == null) style = r.rPr;
    x += r.text.length;
  }
  style = typing ?? style ?? (ps[pi].end == null ? null : _named(ps[pi].end!, 'a:rPr'));
  if (style != null && typing == null && at > 0) {
    // الكتابة بعد نهاية رابط ليست جزءاً منه
    style = style.copy();
    if (at == x || ins.startsWith(' ')) _dropNames(style, {'hlinkClick'});
  }
  // الحذف: ما بين الموضعين، والفقرات تندمج
  if (delB > delA) {
    var q = 0;
    final keep = <_P>[];
    _P? open;
    for (final p in ps) {
      final len = p.runs.fold(0, (a, r) => a + r.text.length), s = q, e = q + len;
      q = e + 1;
      if (e < delA || s > delB) {
        keep.add(p);
        continue;
      }
      final left = <_R>[], right = <_R>[];
      var z = s;
      for (final r in p.runs) {
        final a = z, b = z + r.text.length;
        z = b;
        if (a < delA) left.add(b <= delA ? r : _R(r.text.substring(0, delA - a), r.rPr?.copy()));
        if (b > delB) right.add(a >= delB ? r : _R(r.text.substring(delB - a), r.rPr?.copy()));
      }
      if (open == null) {
        open = _P(p.pPr, [...left, ...right], p.end);
        keep.add(open);
      } else {
        open.runs.addAll(right);
      }
      if (e >= delB) open = e == delB && s <= delA ? null : open;
    }
    ps
      ..clear()
      ..addAll(keep);
  }
  if (ins.isNotEmpty) {
    if (ps.isEmpty) ps.add(_P(null, [], null));
    pi = math.min(pi, ps.length - 1);
    final p = ps[pi], left = <_R>[], right = <_R>[];
    var z = 0;
    for (final r in p.runs) {
      final a = z, b = z + r.text.length;
      z = b;
      if (b <= at) {
        left.add(r);
      } else if (a >= at) {
        right.add(r);
      } else {
        left.add(_R(r.text.substring(0, at - a), r.rPr?.copy()));
        right.add(_R(r.text.substring(at - a), r.rPr?.copy()));
      }
    }
    final lines = ins.split('\n');
    p.runs = [...left, if (lines.first.isNotEmpty) _R(lines.first, style?.copy()), if (lines.length == 1) ...right];
    for (var i = 1; i < lines.length; i++) {
      ps.insert(pi + i, _P(p.pPr?.copy(), [if (lines[i].isNotEmpty) _R(lines[i], style?.copy()), if (i == lines.length - 1) ...right], p.end?.copy()));
    }
  }
  _write(body, _merge(ps));
}

List<_P> _merge(List<_P> ps) {
  for (final p in ps) {
    final out = <_R>[];
    for (final r in p.runs) {
      if (r.text.isEmpty) continue;
      if (out.isNotEmpty && out.last.fld == null && r.fld == null && '${out.last.rPr?.toXmlString()}' == '${r.rPr?.toXmlString()}') {
        out.last.text += r.text;
      } else {
        out.add(r);
      }
    }
    p.runs = out;
  }
  return ps;
}

/// تنسيق الحروف بين [a] و[b] (الكل إذا تساويا): [f] يعدّل خصائص التشغيل.
void styleBody(XmlElement body, int a, int b, void Function(XmlElement rPr) f) {
  final ps = _read(body), all = a >= b;
  XmlElement pr(XmlElement? e) => e ?? pEl('<a:rPr lang="ar-IQ"/>');
  _each(ps, all ? 0 : a, all ? 1 << 30 : b, (p, r) => f(r.rPr = pr(r.rPr)));
  for (final p in ps) {
    // الفقرة الفارغة تأخذ التنسيق للكتابة القادمة
    if (all || p.runs.isEmpty) f(p.end ??= pEl('<a:endParaRPr lang="ar-IQ"/>'));
  }
  _write(body, _merge(ps));
}

/// خصائص الفقرات التي يمر عليها التحديد.
void parasBody(XmlElement body, int a, int b, void Function(XmlElement pPr) f) {
  final ps = _read(body);
  var pos = 0;
  for (final p in ps) {
    final len = p.runs.fold(0, (x, r) => x + r.text.length);
    if (a >= b && a >= 0 ? a >= pos && a <= pos + len : pos <= b && pos + len >= a) f(p.pPr ??= pEl('<a:pPr/>'));
    pos += len + 1;
  }
  _write(body, ps);
}

/// لون الحروف (null = حسب القالب).
void runColor(XmlElement r, String? hex) {
  _dropNames(r, _fills);
  if (hex != null) putOrdered(r, pEl('<a:solidFill><a:srgbClr val="$hex"/></a:solidFill>'), _rPrOrder);
}

void runHighlight(XmlElement r, String? hex) {
  _dropNames(r, {'highlight'});
  if (hex != null) putOrdered(r, pEl('<a:highlight><a:srgbClr val="$hex"/></a:highlight>'), _rPrOrder);
}

void runFont(XmlElement r, String font) {
  for (final n in ['latin', 'cs']) {
    putOrdered(r, pEl('<a:$n typeface="${xmlEsc(font)}"/>'), _rPrOrder);
  }
}

void paraSpacing(XmlElement p, {double? line, double? before, double? after}) {
  if (line != null) putOrdered(p, pEl('<a:lnSpc><a:spcPct val="${(line * 100000).round()}"/></a:lnSpc>'), _pPrOrder);
  if (before != null) putOrdered(p, pEl('<a:spcBef><a:spcPts val="${(before * 100).round()}"/></a:spcBef>'), _pPrOrder);
  if (after != null) putOrdered(p, pEl('<a:spcAft><a:spcPts val="${(after * 100).round()}"/></a:spcAft>'), _pPrOrder);
}

/// العلامة: '' بلا، حرف نقطي، أو نوع ترقيم يبدأ بـ# (مثل #arabicPeriod).
void paraBullet(XmlElement p, String kind, {bool hang = true}) {
  _dropNames(p, {'buNone', 'buAutoNum', 'buChar', 'buBlip', 'buFont', 'buFontTx'});
  if (kind.isEmpty) {
    putOrdered(p, pEl('<a:buNone/>'), _pPrOrder);
    p
      ..setAttribute('marL', '0')
      ..setAttribute('indent', '0');
    return;
  }
  putOrdered(p, pEl('<a:buFont typeface="Arial"/>'), _pPrOrder);
  putOrdered(p, kind.startsWith('#') ? pEl('<a:buAutoNum type="${kind.substring(1)}"/>') : pEl('<a:buChar char="${xmlEsc(kind)}"/>'), _pPrOrder);
  final lvl = int.tryParse(p.getAttribute('lvl') ?? '') ?? 0;
  if (hang && (p.getAttribute('marL') == null || p.getAttribute('marL') == '0')) {
    p
      ..setAttribute('marL', '${342900 + lvl * 457200}')
      ..setAttribute('indent', '-342900');
  }
}

// ───────────── الأشكال ─────────────

XmlElement treeOf(XmlElement slide) => elems(slide, 'spTree').first;

int _nextId(XmlElement slide) => elems(slide, 'cNvPr').fold(1, (m, e) => math.max(m, int.tryParse(e.getAttribute('id') ?? '') ?? 0)) + 1;

/// العنصر الذي فيه خصائص الشكل (spPr)، يُنشأ إن غاب.
XmlElement spPrOf(XmlElement el) {
  final have = child(el, 'spPr');
  if (have != null) return have;
  final e = pEl('<p:spPr/>');
  el.children.insert(el.children.indexOf(el.childElements.first) + 1, e);
  return e;
}

String _xfrm(PBox b, [String tag = 'a:xfrm']) => '<$tag${b.rot == 0 ? '' : ' rot="${((b.rot % 360) * 60000).round()}"'}${b.flipH ? ' flipH="1"' : ''}${b.flipV ? ' flipV="1"' : ''}><a:off x="${(b.x * emu).round()}" y="${(b.y * emu).round()}"/><a:ext cx="${(math.max(0, b.w) * emu).round()}" cy="${(math.max(0, b.h) * emu).round()}"/></$tag>';

/// مكان الشكل وحجمه ودورانه.
void setBox(XmlElement el, PBox b) {
  if (el.localName == 'graphicFrame') {
    final x = child(el, 'xfrm'), n = pEl(_xfrm(b, 'p:xfrm'));
    x == null ? el.children.insert(1, n) : el.children[el.children.indexOf(x)] = n;
    // الجدول: أعمدته وصفوفه بنفس النسبة
    final t = elems(el, 'tbl').firstOrNull;
    if (t != null && x != null) {
      final e = child(x, 'ext');
      double v(XmlElement? e, String a) => double.tryParse(e?.getAttribute(a) ?? '') ?? 0;
      final kx = v(e, 'cx') <= 0 ? 1.0 : b.w * emu / v(e, 'cx'), ky = v(e, 'cy') <= 0 ? 1.0 : b.h * emu / v(e, 'cy');
      if ((kx - 1).abs() > 0.001) {
        for (final c in elems(t, 'gridCol')) {
          c.setAttribute('w', '${(v(c, 'w') * kx).round()}');
        }
      }
      if ((ky - 1).abs() > 0.001) {
        for (final r in elems(t, 'tr')) {
          r.setAttribute('h', '${(v(r, 'h') * ky).round()}');
        }
      }
    }
    return;
  }
  final pr = el.localName == 'grpSp' ? child(el, 'grpSpPr')! : spPrOf(el), old = child(pr, 'xfrm'), n = pEl(_xfrm(b));
  if (old != null && el.localName == 'grpSp') {
    n.children.addAll([for (final k in ['chOff', 'chExt']) if (child(old, k) case final e?) e.copy()]);
  }
  putOrdered(pr, n, _spPrOrder);
}

/// تعبئة الشكل: null بلا تعبئة. [to] لون ثانٍ للتدرّج بزاوية [angle].
void setFill(XmlElement el, String? hex, {String? to, double angle = 90, double alpha = 1}) {
  final pr = spPrOf(el);
  _dropNames(pr, _fills);
  final a = alpha >= 0.999 ? '' : '<a:alpha val="${(alpha * 100000).round()}"/>';
  putOrdered(
      pr,
      pEl(hex == null
          ? '<a:noFill/>'
          : (to == null
              ? '<a:solidFill><a:srgbClr val="$hex">$a</a:srgbClr></a:solidFill>'
              : '<a:gradFill rotWithShape="1"><a:gsLst><a:gs pos="0"><a:srgbClr val="$hex">$a</a:srgbClr></a:gs><a:gs pos="100000"><a:srgbClr val="$to">$a</a:srgbClr></a:gs></a:gsLst><a:lin ang="${(angle * 60000).round()}" scaled="0"/></a:gradFill>')),
      _spPrOrder);
}

/// إطار الشكل أو لون الخط: null بلا إطار.
void setOutline(XmlElement el, String? hex, {double? width, String? dash, String? head, String? tail}) {
  final pr = spPrOf(el), old = child(pr, 'ln');
  if (hex == null) {
    putOrdered(pr, pEl('<a:ln><a:noFill/></a:ln>'), _spPrOrder);
    return;
  }
  final w = width == null ? old?.getAttribute('w') : '${(width * emu).round()}', d = dash ?? child(old ?? pr, 'prstDash')?.getAttribute('val');
  String end(String n, String? v) {
    final t = v ?? (old == null ? null : child(old, n)?.getAttribute('type'));
    return t == null || t == 'none' ? '' : '<a:$n type="$t"/>';
  }

  putOrdered(pr, pEl('<a:ln${w == null ? '' : ' w="$w"'}><a:solidFill><a:srgbClr val="$hex"/></a:solidFill>${d == null || d == 'solid' ? '' : '<a:prstDash val="$d"/>'}${end('headEnd', head)}${end('tailEnd', tail)}</a:ln>'), _spPrOrder);
}

/// تعبئة وإطار منسوخان من شكل آخر.
void putLook(XmlElement el, XmlElement? fill, XmlElement? line) {
  final pr = spPrOf(el);
  if (fill != null) {
    _dropNames(pr, _fills);
    putOrdered(pr, fill.copy(), _spPrOrder);
  }
  if (line != null) putOrdered(pr, line.copy(), _spPrOrder);
}

void setGeom(XmlElement el, String prst) {
  final pr = spPrOf(el);
  _dropNames(pr, {'custGeom', 'prstGeom'});
  putOrdered(pr, pEl('<a:prstGeom prst="$prst"><a:avLst/></a:prstGeom>'), _spPrOrder);
}

void setShadow(XmlElement el, bool on) {
  final pr = spPrOf(el);
  putOrdered(pr, pEl(on ? '<a:effectLst><a:outerShdw blurRad="50800" dist="38100" dir="2700000" algn="tl" rotWithShape="0"><a:prstClr val="black"><a:alpha val="40000"/></a:prstClr></a:outerShdw></a:effectLst>' : '<a:effectLst/>'), _spPrOrder);
}

XmlElement bodyOf(XmlElement el) {
  final have = child(el, 'txBody');
  if (have != null) return have;
  final e = pEl('<p:txBody><a:bodyPr rtlCol="1" anchor="ctr"/><a:lstStyle/><a:p><a:pPr algn="ctr" rtl="1"/></a:p></p:txBody>');
  el.children.add(e);
  return e;
}

/// محاذاة النص عمودياً (t، ctr، b) وملاءمته واتجاهه وهوامشه.
void setTextBox(XmlElement body, {String? anchor, String? fit, String? vert, bool? wrap, double? inset}) {
  final b = child(body, 'bodyPr') ?? pEl('<a:bodyPr/>');
  if (b.parent == null) body.children.insert(0, b);
  if (anchor != null) b.setAttribute('anchor', anchor);
  if (vert != null) _attr(b, 'vert', vert == 'horz' ? null : vert);
  if (wrap != null) b.setAttribute('wrap', wrap ? 'square' : 'none');
  if (inset != null) {
    for (final n in ['lIns', 'tIns', 'rIns', 'bIns']) {
      b.setAttribute(n, '${(inset * emu).round()}');
    }
  }
  if (fit != null) {
    _dropNames(b, {'noAutofit', 'normAutofit', 'spAutoFit'});
    b.children.insert(0, pEl(switch (fit) { 'norm' => '<a:normAutofit/>', 'shape' => '<a:spAutoFit/>', _ => '<a:noAutofit/>' }));
  }
}

/// نسبة تصغير النص المحسوبة ليبقى داخل الشكل (1 = بلا تصغير).
void setFitScale(XmlElement body, double k) {
  final b = child(body, 'bodyPr'), n = b == null ? null : child(b, 'normAutofit');
  if (n == null) return;
  _attr(n, 'fontScale', k >= 0.999 ? null : '${(k * 100000).round()}');
  _attr(n, 'lnSpcReduction', k >= 0.95 ? null : '10000');
}

XmlElement addShape(XmlElement slide, String prst, PBox b, {String text = '', String? fill, String? line, bool textBox = false}) {
  final id = _nextId(slide), ar = text.isEmpty || isRtlText(text);
  final style = textBox ? '' : '<p:style><a:lnRef idx="2"><a:schemeClr val="accent1"><a:shade val="50000"/></a:schemeClr></a:lnRef><a:fillRef idx="1"><a:schemeClr val="accent1"/></a:fillRef><a:effectRef idx="0"><a:schemeClr val="accent1"/></a:effectRef><a:fontRef idx="minor"><a:schemeClr val="lt1"/></a:fontRef></p:style>';
  final e = pEl('<p:sp><p:nvSpPr><p:cNvPr id="$id" name="${textBox ? 'مربع نص' : 'شكل'} $id"/><p:cNvSpPr${textBox ? ' txBox="1"' : ''}/><p:nvPr/></p:nvSpPr><p:spPr>${_xfrm(b)}<a:prstGeom prst="$prst"><a:avLst/></a:prstGeom>${textBox ? '<a:noFill/>' : ''}</p:spPr>$style'
      '<p:txBody><a:bodyPr wrap="square" rtlCol="${ar ? 1 : 0}"${textBox ? '' : ' anchor="ctr"'}>${textBox ? '<a:spAutoFit/>' : ''}</a:bodyPr><a:lstStyle/><a:p><a:pPr algn="${textBox ? (ar ? 'r' : 'l') : 'ctr'}"${ar ? ' rtl="1"' : ''}/>${text.isEmpty ? '' : '<a:r><a:rPr lang="${ar ? 'ar-IQ' : 'en-US'}"/><a:t>${xmlEsc(text)}</a:t></a:r>'}<a:endParaRPr lang="ar-IQ"/></a:p></p:txBody></p:sp>');
  if (fill != null) setFill(e, fill);
  if (line != null) setOutline(e, line);
  treeOf(slide).children.add(e);
  return e;
}

/// خط أو سهم من نقطة إلى نقطة.
XmlElement addLine(XmlElement slide, double x1, double y1, double x2, double y2, {bool arrow = false, String color = '404040', double width = 2}) {
  final id = _nextId(slide), b = PBox(math.min(x1, x2), math.min(y1, y2), (x2 - x1).abs(), (y2 - y1).abs(), flipH: x2 < x1, flipV: y2 < y1);
  final e = pEl('<p:cxnSp><p:nvCxnSpPr><p:cNvPr id="$id" name="خط $id"/><p:cNvCxnSpPr/><p:nvPr/></p:nvCxnSpPr><p:spPr>${_xfrm(b)}<a:prstGeom prst="straightConnector1"><a:avLst/></a:prstGeom></p:spPr></p:cxnSp>');
  setOutline(e, color, width: width, tail: arrow ? 'triangle' : null);
  treeOf(slide).children.add(e);
  return e;
}

/// اسم ملف الصورة داخل الحزمة (نفس الصورة لا تتكرر)، وعلاقتها بالشريحة.
String _mediaRel(PptxPkg pkg, String slidePath, Uint8List data) {
  final jpg = data[0] == 0xFF && data[1] == 0xD8, png = data[0] == 0x89, gif = data[0] == 0x47;
  final ext = jpg ? 'jpeg' : (png ? 'png' : (gif ? 'gif' : ''));
  if (ext.isEmpty) throw const FormatException('صيغة الصورة غير مدعومة');
  final same = pkg.parts.entries.where((e) => e.key.startsWith('ppt/media/') && identical(e.value, data)).firstOrNull;
  final path = same?.key ?? pkg.freeName('ppt/media', 'nexa_image', ext);
  pkg.parts[path] = data;
  pkg.ensureDefault(ext, 'image/$ext');
  return pkg.addRel(slidePath, '$_rel/image', '../media/${path.split('/').last}');
}

XmlElement addPicture(PptxPkg pkg, String slidePath, Uint8List data, {PBox? box}) {
  final slide = pkg.xml(slidePath)!.rootElement, im = img.decodeImage(data);
  if (im == null) throw const FormatException('تعذّرت قراءة الصورة');
  final (sw, sh) = pkg.size;
  final k = math.min(sw * 0.6 / im.width, sh * 0.6 / im.height), w = im.width * k, h = im.height * k;
  final b = box ?? PBox((sw - w) / 2, (sh - h) / 2, w, h), id = _nextId(slide), rid = _mediaRel(pkg, slidePath, data);
  final e = pEl('<p:pic><p:nvPicPr><p:cNvPr id="$id" name="صورة $id"/><p:cNvPicPr><a:picLocks noChangeAspect="1"/></p:cNvPicPr><p:nvPr/></p:nvPicPr><p:blipFill><a:blip r:embed="$rid"/><a:stretch><a:fillRect/></a:stretch></p:blipFill><p:spPr>${_xfrm(b)}<a:prstGeom prst="rect"><a:avLst/></a:prstGeom></p:spPr></p:pic>');
  treeOf(slide).children.add(e);
  return e;
}

void replacePicture(PptxPkg pkg, String slidePath, XmlElement pic, Uint8List data) {
  final b = elems(pic, 'blip').first, rid = _mediaRel(pkg, slidePath, data);
  b.attributes.removeWhere((a) => a.name.local == 'embed');
  b.attributes.add(XmlAttribute(XmlName.fromString('r:embed'), rid));
  for (final s in elems(pic, 'srcRect').toList()) {
    s.parent!.children.remove(s);
  }
}

/// قصّ الصورة: نسبة ما يُحذف من كل جهة.
void cropPicture(XmlElement pic, (double, double, double, double) c) {
  final bf = child(pic, 'blipFill')!;
  _dropNames(bf, {'srcRect'});
  final (l, t, r, b) = c;
  if (l + t + r + b <= 0) return;
  int v(double x) => (x.clamp(0, 0.95) * 100000).round();
  bf.children.insert(bf.children.indexOf(child(bf, 'blip')!) + 1, pEl('<a:srcRect l="${v(l)}" t="${v(t)}" r="${v(r)}" b="${v(b)}"/>'));
}

XmlElement addTable(XmlElement slide, List<List<String>> rows, PBox b, {bool rtl = true}) {
  final id = _nextId(slide), n = rows.first.length, cw = (b.w * emu / n).round(), rh = (b.h * emu / rows.length).round();
  final sb = StringBuffer();
  for (final r in rows) {
    sb.write('<a:tr h="$rh">');
    for (final c in r) {
      final ar = c.isEmpty ? rtl : isRtlText(c);
      sb.write('<a:tc><a:txBody><a:bodyPr/><a:lstStyle/><a:p><a:pPr algn="ctr"${ar ? ' rtl="1"' : ''}/>${c.isEmpty ? '' : '<a:r><a:rPr lang="${ar ? 'ar-IQ' : 'en-US'}"/><a:t>${xmlEsc(c)}</a:t></a:r>'}<a:endParaRPr lang="ar-IQ"/></a:p></a:txBody><a:tcPr anchor="ctr"/></a:tc>');
    }
    sb.write('</a:tr>');
  }
  final e = pEl('<p:graphicFrame><p:nvGraphicFramePr><p:cNvPr id="$id" name="جدول $id"/><p:cNvGraphicFramePr><a:graphicFrameLocks noGrp="1"/></p:cNvGraphicFramePr><p:nvPr/></p:nvGraphicFramePr>${_xfrm(b, 'p:xfrm')}<a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/table"><a:tbl>'
      '<a:tblPr${rtl ? ' rtl="1"' : ''} firstRow="1" bandRow="1"><a:tableStyleId>{5C22544A-7EE6-4342-B048-85BDC9FD1C3A}</a:tableStyleId></a:tblPr><a:tblGrid>${'<a:gridCol w="$cw"/>' * n}</a:tblGrid>$sb</a:tbl></a:graphicData></a:graphic></p:graphicFrame>');
  treeOf(slide).children.add(e);
  return e;
}

XmlElement addChartShape(PptxPkg pkg, String slidePath, ChartKind kind, List<List<String>> rows, String title, PBox b) {
  final slide = pkg.xml(slidePath)!.rootElement, id = _nextId(slide);
  final path = chartXml(pkg, 'ppt', kind, rows, title), rid = pkg.addRel(slidePath, '$_rel/chart', '../charts/${path.split('/').last}');
  final e = pEl('<p:graphicFrame><p:nvGraphicFramePr><p:cNvPr id="$id" name="رسم بياني $id"/><p:cNvGraphicFramePr/><p:nvPr/></p:nvGraphicFramePr>${_xfrm(b, 'p:xfrm')}<a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/chart"><c:chart xmlns:c="http://schemas.openxmlformats.org/drawingml/2006/chart" r:id="$rid"/></a:graphicData></a:graphic></p:graphicFrame>');
  treeOf(slide).children.add(e);
  return e;
}

/// نسخة تحمل معها تعريف كل بادئة تستعملها ومعرّفة في أصل ملفها (a14، p14…): بدونه يصير الملف تالفاً في الشريحة الأخرى.
XmlElement _detach(XmlElement el) {
  final e = el.copy(), need = <String>{}, have = <String>{};
  for (final x in [e, ...e.descendants.whereType<XmlElement>()]) {
    for (final n in [x.name, for (final a in x.attributes) a.name]) {
      final p = n.prefix;
      if (p != null && p != 'xmlns' && p != 'xml') need.add(p);
    }
    for (final a in x.attributes) {
      if (a.name.prefix == 'xmlns') have.add(a.name.local);
    }
    // بادئات مذكورة كنص (mc:Choice Requires="p14")
    need.addAll((x.getAttribute('Requires') ?? '').split(' ').where((s) => s.isNotEmpty));
  }
  for (final p in need.difference(have)) {
    for (XmlElement? up = el; up != null; up = up.parentElement) {
      final a = up.attributes.where((a) => a.name.prefix == 'xmlns' && a.name.local == p).firstOrNull;
      if (a != null) {
        e.attributes.add(a.copy());
        break;
      }
    }
  }
  return e;
}

/// نسخة من شكل في الشريحة نفسها أو غيرها (الصور تتبعه)، مزاحة قليلاً.
XmlElement copyShape(PptxPkg pkg, String from, XmlElement el, String to, {double shift = 14}) {
  final slide = pkg.xml(to)!.rootElement, e = _detach(el);
  var id = _nextId(slide);
  for (final c in elems(e, 'cNvPr')) {
    c.setAttribute('id', '${id++}');
  }
  if (from != to) {
    final rels = pkg.relMap(from), done = <String, String>{};
    for (final x in [e, ...e.descendants.whereType<XmlElement>()]) {
      for (final a in x.attributes.where((a) => a.value.startsWith('rId') && a.name.prefix != null)) {
        final r = rels[a.value];
        if (r == null) continue;
        a.value = done[a.value] ??= pkg.addRel(to, r.$1, r.$2, external: r.$3);
      }
    }
  }
  // خانة منسوخة تصير شكلاً عادياً بمكانها الحالي
  treeOf(slide).children.add(e);
  final off = elems(e, 'off').firstOrNull;
  if (off != null && shift != 0) {
    for (final n in ['x', 'y']) {
      off.setAttribute(n, '${(int.tryParse(off.getAttribute(n) ?? '') ?? 0) + (shift * emu).round()}');
    }
  }
  return e;
}

/// ترتيب الشكل: front للأمام، back للخلف، up خطوة للأمام، down خطوة للخلف.
void orderShape(XmlElement el, String how) {
  final p = el.parentElement!, kids = [for (final e in p.childElements) if (const {'sp', 'pic', 'cxnSp', 'graphicFrame', 'grpSp', 'AlternateContent'}.contains(e.localName)) e], i = kids.indexOf(el);
  final to = switch (how) { 'front' => kids.length - 1, 'back' => 0, 'up' => math.min(kids.length - 1, i + 1), _ => math.max(0, i - 1) };
  if (to == i) return;
  final mark = kids[to];
  p.children.remove(el);
  p.children.insert(p.children.indexOf(mark) + (to > i ? 1 : 0), el);
}

/// يجمع أشكالاً في مجموعة واحدة.
XmlElement groupShapes(XmlElement slide, List<PShape> l) {
  final x = l.map((s) => s.box.x).reduce(math.min), y = l.map((s) => s.box.y).reduce(math.min), r = l.map((s) => s.box.x + s.box.w).reduce(math.max), b = l.map((s) => s.box.y + s.box.h).reduce(math.max);
  final id = _nextId(slide);
  int v(double d) => (d * emu).round();
  final g = pEl('<p:grpSp><p:nvGrpSpPr><p:cNvPr id="$id" name="مجموعة $id"/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr><a:xfrm><a:off x="${v(x)}" y="${v(y)}"/><a:ext cx="${v(r - x)}" cy="${v(b - y)}"/><a:chOff x="${v(x)}" y="${v(y)}"/><a:chExt cx="${v(r - x)}" cy="${v(b - y)}"/></a:xfrm></p:grpSpPr></p:grpSp>');
  final tree = treeOf(slide), order = tree.childElements.toList();
  l.sort((a, b) => order.indexOf(a.el) - order.indexOf(b.el));
  tree.children.insert(tree.children.indexOf(l.last.el) + 1, g);
  for (final s in l) {
    // شكل يرث مكانه من التخطيط: يُكتب مكانه الحالي قبل دخوله المجموعة
    if (s.ph != null) {
      setBox(s.el, s.box);
      for (final p in elems(s.el, 'ph').toList()) {
        p.parent!.children.remove(p);
      }
    }
    tree.children.remove(s.el);
    g.children.add(s.el);
  }
  return g;
}

/// يفك المجموعة: كل شكل بمكانه الظاهر. يرجع عناصرها.
List<XmlElement> ungroup(PShape g) {
  final tree = g.el.parentElement!, at = tree.children.indexOf(g.el), out = <XmlElement>[];
  for (final s in g.children) {
    var b = s.box;
    if (g.box.rot != 0) {
      final a = g.box.rot * math.pi / 180, dx = b.cx - g.box.cx, dy = b.cy - g.box.cy, cx = g.box.cx + dx * math.cos(a) - dy * math.sin(a), cy = g.box.cy + dx * math.sin(a) + dy * math.cos(a);
      b = PBox(cx - b.w / 2, cy - b.h / 2, b.w, b.h, rot: b.rot + g.box.rot, flipH: b.flipH, flipV: b.flipV);
    }
    final e = s.el;
    e.parent!.children.remove(e);
    setBox(e, b);
    out.add(e);
  }
  tree.children.remove(g.el);
  tree.children.insertAll(math.min(at, tree.children.length), out);
  return out;
}

// ───────────── جدول الشريحة ─────────────

XmlElement _emptyLike(XmlElement tc) {
  final n = tc.copy();
  for (final a in ['gridSpan', 'rowSpan', 'hMerge', 'vMerge']) {
    n.removeAttribute(a);
  }
  final b = child(n, 'txBody');
  if (b != null) {
    final ps = _read(b), p = ps.firstOrNull ?? _P(null, [], null);
    _write(b, [_P(p.pPr, [], p.end ?? (p.runs.firstOrNull?.rPr == null ? null : _named(p.runs.first.rPr!, 'a:endParaRPr')))]);
  }
  return n;
}

List<XmlElement> _trs(XmlElement t) => t.childElements.where((e) => e.localName == 'tr').toList();
List<XmlElement> _tcs(XmlElement tr) => tr.childElements.where((e) => e.localName == 'tc').toList();
int _span(XmlElement e, String a) => int.tryParse(e.getAttribute(a) ?? '') ?? 1;

void tableRowAdd(XmlElement frame, int r, {required bool below}) {
  final t = elems(frame, 'tbl').first, tr = _trs(t)[r], n = tr.copy();
  _ids(n);
  final old = _tcs(n);
  for (final c in old) {
    n.children[n.children.indexOf(c)] = _emptyLike(c);
  }
  t.children.insert(t.children.indexOf(tr) + (below ? 1 : 0), n);
  _grow(frame, h: double.parse(tr.getAttribute('h') ?? '0'));
}

void tableRowDel(XmlElement frame, int r) {
  final t = elems(frame, 'tbl').first, trs = _trs(t);
  if (trs.length <= 1) return;
  final tr = trs[r];
  for (final c in _tcs(tr)) {
    if (_span(c, 'rowSpan') > 1 || c.getAttribute('vMerge') == '1') throw const FormatException('في الصف خلايا مدمجة عمودياً. ألغِ دمجها أولاً');
  }
  t.children.remove(tr);
  _grow(frame, h: -double.parse(tr.getAttribute('h') ?? '0'));
}

void tableColAdd(XmlElement frame, int c, {required bool after}) {
  final t = elems(frame, 'tbl').first, g = child(t, 'tblGrid')!, cols = g.childElements.toList(), n = cols[c].copy();
  _ids(n);
  g.children.insert(g.children.indexOf(cols[c]) + (after ? 1 : 0), n);
  for (final tr in _trs(t)) {
    final tc = _tcs(tr)[c];
    tr.children.insert(tr.children.indexOf(tc) + (after ? 1 : 0), _emptyLike(tc));
  }
  _fitCols(frame);
}

void tableColDel(XmlElement frame, int c) {
  final t = elems(frame, 'tbl').first, g = child(t, 'tblGrid')!, cols = g.childElements.toList();
  if (cols.length <= 1) return;
  for (final tr in _trs(t)) {
    final tc = _tcs(tr)[c];
    if (_span(tc, 'gridSpan') > 1 || tc.getAttribute('hMerge') == '1') throw const FormatException('في العمود خلايا مدمجة أفقياً. ألغِ دمجها أولاً');
  }
  g.children.remove(cols[c]);
  for (final tr in _trs(t)) {
    tr.children.remove(_tcs(tr)[c]);
  }
  _fitCols(frame);
}

/// معرّفات الصفوف والأعمدة (extLst) فريدة: المنسوخ بلا معرّف.
void _ids(XmlElement e) => _dropNames(e, {'extLst'});

void _grow(XmlElement frame, {double h = 0}) {
  final x = child(frame, 'xfrm'), e = x == null ? null : child(x, 'ext');
  if (e != null) e.setAttribute('cy', '${math.max(0, (double.tryParse(e.getAttribute('cy') ?? '') ?? 0) + h).round()}');
}

/// الأعمدة تملأ عرض الجدول الحالي.
void _fitCols(XmlElement frame) {
  final cols = elems(frame, 'gridCol').toList(), x = child(frame, 'xfrm'), e = x == null ? null : child(x, 'ext');
  double w(XmlElement c) => double.tryParse(c.getAttribute('w') ?? '') ?? 0;
  final sum = cols.fold(0.0, (a, c) => a + w(c)), want = double.tryParse(e?.getAttribute('cx') ?? '') ?? sum;
  for (final c in cols) {
    c.setAttribute('w', '${(w(c) * want / math.max(1, sum)).round()}');
  }
}

/// دمج الخلية مع التالية أو التي تحتها.
void tableCellMerge(XmlElement frame, int r, int c, {required bool down}) {
  final trs = _trs(elems(frame, 'tbl').first), a = _tcs(trs[r])[c], gs = _span(a, 'gridSpan'), rs = _span(a, 'rowSpan');
  if (!down) {
    if (c + gs >= _tcs(trs[r]).length) throw const FormatException('لا توجد خلية بعدها في الصف');
    if (rs > 1) throw const FormatException('الخلية مدمجة عمودياً. ألغِ دمجها أولاً');
    final b = _tcs(trs[r])[c + gs], n = _span(b, 'gridSpan');
    if (_span(b, 'rowSpan') > 1 || b.getAttribute('vMerge') == '1') throw const FormatException('الخلية التالية مدمجة عمودياً');
    _join(a, b);
    a.setAttribute('gridSpan', '${gs + n}');
    b
      ..removeAttribute('gridSpan')
      ..setAttribute('hMerge', '1');
  } else {
    if (r + rs >= trs.length) throw const FormatException('لا يوجد صف تحتها');
    final row = _tcs(trs[r + rs]), b = row[c], n = _span(b, 'rowSpan');
    if (_span(b, 'gridSpan') != gs || b.getAttribute('hMerge') == '1') throw const FormatException('الخلية التي تحتها بعرض مختلف');
    _join(a, b);
    a.setAttribute('rowSpan', '${rs + n}');
    for (var k = 0; k < gs; k++) {
      row[c + k]
        ..removeAttribute('rowSpan')
        ..setAttribute('vMerge', '1');
    }
  }
}

void _join(XmlElement a, XmlElement b) {
  final x = child(a, 'txBody')!, y = child(b, 'txBody')!, t = bodyText(y).trim();
  if (t.isEmpty) return;
  final p = _read(x), q = _read(y);
  _write(x, [if (bodyText(x).trim().isNotEmpty) ...p, ...q]);
  _write(y, [_P(q.first.pPr, [], q.first.end)]);
}

void tableCellSplit(XmlElement frame, int r, int c) {
  final trs = _trs(elems(frame, 'tbl').first), a = _tcs(trs[r])[c], gs = _span(a, 'gridSpan'), rs = _span(a, 'rowSpan');
  if (gs == 1 && rs == 1) throw const FormatException('الخلية غير مدمجة');
  for (var i = 0; i < rs; i++) {
    for (var k = 0; k < gs; k++) {
      final x = _tcs(trs[r + i])[c + k];
      for (final n in ['gridSpan', 'rowSpan', 'hMerge', 'vMerge']) {
        x.removeAttribute(n);
      }
    }
  }
}

void cellFill(XmlElement tc, String? hex) {
  final pr = child(tc, 'tcPr') ?? pEl('<a:tcPr/>');
  if (pr.parent == null) tc.children.add(pr);
  _dropNames(pr, _fills);
  final at = pr.children.lastIndexWhere((e) => e is XmlElement && e.localName.startsWith('ln')) + 1;
  pr.children.insert(at, pEl(hex == null ? '<a:noFill/>' : '<a:solidFill><a:srgbClr val="$hex"/></a:solidFill>'));
}

void cellAnchor(XmlElement tc, String a) {
  final pr = child(tc, 'tcPr') ?? pEl('<a:tcPr/>');
  if (pr.parent == null) tc.children.add(pr);
  pr.setAttribute('anchor', a);
}

/// أنماط الجداول المعروفة في بوربوينت.
const slideTableStyles = [
  ('{5C22544A-7EE6-4342-B048-85BDC9FD1C3A}', 'متوسط، لون 1'), ('{21E4AEA4-8DFA-4A89-87EB-49C32662AFE0}', 'متوسط، لون 2'), ('{F5AB1C69-6EDB-4FF4-983F-18BD219EF322}', 'متوسط، لون 3'), //
  ('{00A15C55-8517-42AA-B614-E9B94910E393}', 'متوسط، لون 4'), ('{7DF18680-E054-41AD-8BC1-D1AEF772440D}', 'متوسط، لون 5'), ('{93296810-A885-4BE3-A3E7-6D5BEEA58F35}', 'متوسط، لون 6'), //
  ('{5940675A-B579-460E-94D1-54222C63F5DA}', 'شبكة بلا ألوان'), ('{2D5ABB26-0587-4C30-8999-92F81FD0307C}', 'بلا نمط ولا شبكة'),
];

void tableStyle(XmlElement frame, {String? id, bool? header, bool? bands, bool? firstCol, bool? total, bool? rtl}) {
  final t = elems(frame, 'tbl').first, pr = child(t, 'tblPr') ?? pEl('<a:tblPr/>');
  if (pr.parent == null) t.children.insert(0, pr);
  void flag(String n, bool? v) {
    if (v != null) _attr(pr, n, v ? '1' : null);
  }

  flag('firstRow', header);
  flag('bandRow', bands);
  flag('firstCol', firstCol);
  flag('lastRow', total);
  flag('rtl', rtl);
  if (id != null) {
    _dropNames(pr, {'tableStyleId'});
    pr.children.add(pEl('<a:tableStyleId>$id</a:tableStyleId>'));
  }
}

// ───────────── التصميم ─────────────

/// خلفية الشريحة: لون، أو تدرّج، أو صورة. الكل null = خلفية القالب.
void setBackground(PptxPkg pkg, String slidePath, {String? hex, String? to, double angle = 90, Uint8List? image}) {
  final c = child(pkg.xml(slidePath)!.rootElement, 'cSld')!;
  _dropNames(c, {'bg'});
  if (hex == null && image == null) return;
  final f = image != null
      ? '<a:blipFill dpi="0" rotWithShape="1"><a:blip r:embed="${_mediaRel(pkg, slidePath, image)}"/><a:stretch><a:fillRect/></a:stretch></a:blipFill>'
      : (to == null ? '<a:solidFill><a:srgbClr val="$hex"/></a:solidFill>' : '<a:gradFill rotWithShape="1"><a:gsLst><a:gs pos="0"><a:srgbClr val="$hex"/></a:gs><a:gs pos="100000"><a:srgbClr val="$to"/></a:gs></a:gsLst><a:lin ang="${(angle * 60000).round()}" scaled="0"/></a:gradFill>');
  c.children.insert(0, pEl('<p:bg><p:bgPr>$f<a:effectLst/></p:bgPr></p:bg>'));
}

/// سمات جاهزة: الاسم، الألوان (داكن1، فاتح1، داكن2، فاتح2، ثم 6 ألوان مميزة)، خط العناوين والنص.
const slideThemes = [
  ('أوفيس', ['000000', 'FFFFFF', '44546A', 'E7E6E6', '4472C4', 'ED7D31', 'A5A5A5', 'FFC000', '5B9BD5', '70AD47'], 'Calibri'),
  ('رسمي أزرق', ['1B2A41', 'FFFFFF', '1F3864', 'DCE6F2', '1F4E79', '2E75B6', '9DC3E6', 'C9A227', '548235', '7F7F7F'], 'Arial'),
  ('فحمي وذهبي', ['F5F1E6', '1C1F26', 'E8C97A', '2B303B', 'E5B34B', 'C08A2B', '8E9AAF', 'F2D492', 'B0843C', '6B7280'], 'Tahoma'),
  ('أخضر', ['1D2B1F', 'FFFFFF', '375623', 'E8F1E4', '548235', '70AD47', 'A9D18E', 'BF9000', '2E75B6', '7F7F7F'], 'Arial'),
  ('خمري', ['2B1620', 'FFFFFF', '7B1E3A', 'F7E9ED', '9C2A4F', 'C55A7C', 'E0A3B6', 'BF9000', '44546A', '7F7F7F'], 'Simplified Arabic'),
  ('بسيط رمادي', ['262626', 'FFFFFF', '404040', 'F2F2F2', '595959', '7F7F7F', 'A6A6A6', 'C00000', '2E75B6', 'BF9000'], 'Tahoma'),
];

/// يبدّل ألوان القالب (إن كانت [c] غير فارغة) وخطوطه: كل ما يستعمل ألوان السمة في كل الشرائح يتغير.
void applySlideTheme(PptxPkg pkg, List<String> c, String font) {
  const names = ['dk1', 'lt1', 'dk2', 'lt2', 'accent1', 'accent2', 'accent3', 'accent4', 'accent5', 'accent6'];
  for (final p in pkg.parts.keys.where((k) => RegExp(r'^ppt/slideMasters/slideMaster\d+\.xml$').hasMatch(k)).toList()) {
    final t = pkg.related(p, 'theme');
    if (t == null || !pkg.has(t)) continue;
    final root = pkg.xml(t)!.rootElement, s = elems(root, 'clrScheme').firstOrNull;
    if (s != null && c.isNotEmpty) {
      for (final (i, n) in names.indexed) {
        final e = child(s, n);
        if (e == null) continue;
        e.children
          ..clear()
          ..add(pEl('<a:srgbClr val="${c[i]}"/>'));
      }
    }
    for (final k in ['majorFont', 'minorFont']) {
      final f = elems(root, k).firstOrNull;
      if (f == null) continue;
      for (final n in ['latin', 'cs']) {
        child(f, n)?.setAttribute('typeface', font);
      }
      for (final x in f.childElements.where((x) => x.localName == 'font' && x.getAttribute('script') == 'Arab')) {
        x.setAttribute('typeface', font);
      }
    }
  }
}

// ───────────── الانتقالات والحركات ─────────────

const slideTransitions = [
  ('', 'بلا انتقال'), ('fade', 'تلاشٍ'), ('push', 'دفع'), ('wipe', 'مسح'), ('split', 'انقسام'), ('cover', 'تغطية'), ('uncover', 'كشف'), ('cut', 'قطع'), ('circle', 'دائرة'), ('diamond', 'معيّن'), ('zoom', 'تكبير'), ('checker', 'رقعة شطرنج'), ('blinds', 'ستائر'), ('dissolve', 'ذوبان'), ('random', 'عشوائي'),
];

XmlElement? _transitionEl(XmlElement slide) => elems(slide, 'transition').firstOrNull;

/// (النوع، السرعة slow/med/fast، الانتقال بعد ثوانٍ أو null).
(String, String, double?) transitionOf(XmlElement slide) {
  final t = _transitionEl(slide);
  if (t == null) return ('', 'med', null);
  final k = t.childElements.where((e) => slideTransitions.any((x) => x.$1 == e.localName || (x.$1 == 'uncover' && e.localName == 'pull'))).firstOrNull?.localName ?? '';
  final adv = double.tryParse(t.getAttribute('advTm') ?? '');
  return (k == 'pull' ? 'uncover' : k, t.getAttribute('spd') ?? 'fast', adv == null ? null : adv / 1000);
}

void setTransition(XmlElement slide, String kind, {String speed = 'med', double? after}) {
  for (final t in elems(slide, 'transition').toList()) {
    // قد تكون داخل AlternateContent
    final up = t.parentElement;
    if (up == null) continue;
    final alt = up.localName == 'Choice' || up.localName == 'Fallback' ? up.parentElement : null;
    alt != null ? alt.parent?.children.remove(alt) : up.children.remove(t);
  }
  if (kind.isEmpty && after == null) return;
  final body = kind.isEmpty ? '' : (kind == 'uncover' ? '<p:pull dir="r"/>' : '<p:$kind${const {'push', 'wipe', 'cover'}.contains(kind) ? ' dir="r"' : ''}/>');
  final e = pEl('<p:transition spd="$speed"${after == null ? '' : ' advTm="${(after * 1000).round()}"'}>$body</p:transition>');
  final timing = child(slide, 'timing'), ext = child(slide, 'extLst'), before = timing ?? ext;
  before == null ? slide.children.add(e) : slide.children.insert(slide.children.indexOf(before), e);
}

/// حركة دخول شكل: رقمه، ونوعها، وهل تنتظر النقر.
class SlideAnim {
  const SlideAnim(this.shape, this.effect, {this.click = true, this.seconds = 0.5});
  final int shape;

  /// appear ظهور، fade تلاشٍ، fly دخول من الأسفل، zoom تكبير، wipe مسح.
  final String effect;
  final bool click;
  final double seconds;
}

const slideEffects = [('appear', 'ظهور'), ('fade', 'تلاشٍ'), ('fly', 'دخول من الأسفل'), ('zoom', 'تكبير'), ('wipe', 'مسح')];
const _presets = {'appear': (1, 0), 'fly': (2, 4), 'fade': (10, 0), 'wipe': (22, 4), 'zoom': (23, 16)};

List<SlideAnim> animsOf(XmlElement slide) {
  final t = child(slide, 'timing');
  if (t == null) return const [];
  final out = <SlideAnim>[];
  for (final c in elems(t, 'cTn').where((e) => e.getAttribute('presetClass') == 'entr')) {
    final id = int.tryParse(elems(c, 'spTgt').firstOrNull?.getAttribute('spid') ?? '');
    if (id == null || out.any((a) => a.shape == id)) continue;
    final k = _presets.entries.where((e) => '${e.value.$1}' == c.getAttribute('presetID')).firstOrNull?.key ?? 'fade';
    final d = elems(c, 'cTn').map((e) => double.tryParse(e.getAttribute('dur') ?? '') ?? 0).fold(0.0, math.max);
    out.add(SlideAnim(id, k, click: c.getAttribute('nodeType') == 'clickEffect', seconds: d <= 1 ? 0.5 : d / 1000));
  }
  return out;
}

void setAnims(XmlElement slide, List<SlideAnim> l) {
  _dropNames(slide, {'timing'});
  if (l.isEmpty) return;
  var id = 3;
  final sb = StringBuffer();
  // كل نقرة تبدأ مجموعة، وما «مع السابق» يدخل معها
  final groups = <List<SlideAnim>>[];
  for (final a in l) {
    if (a.click || groups.isEmpty) {
      groups.add([a]);
    } else {
      groups.last.add(a);
    }
  }
  for (final (gi, g) in groups.indexed) {
    // أول حركة بلا نقر: تبدأ وحدها مع ظهور الشريحة
    final auto = gi == 0 && !g.first.click;
    sb.write('<p:par><p:cTn id="${id++}" fill="hold"><p:stCondLst><p:cond delay="indefinite"/>${auto ? '<p:cond evt="onBegin" delay="0"><p:tn val="2"/></p:cond>' : ''}</p:stCondLst><p:childTnLst><p:par><p:cTn id="${id++}" fill="hold"><p:stCondLst><p:cond delay="0"/></p:stCondLst><p:childTnLst>');
    for (final (i, a) in g.indexed) {
      final (preset, sub) = _presets[a.effect] ?? const (10, 0);
      final dur = (a.seconds * 1000).round(), tgt = '<p:tgtEl><p:spTgt spid="${a.shape}"/></p:tgtEl>';
      String anim(String attr, String from, String to) => '<p:anim calcmode="lin" valueType="num"><p:cBhvr additive="base"><p:cTn id="${id++}" dur="$dur" fill="hold"/>$tgt<p:attrNameLst><p:attrName>$attr</p:attrName></p:attrNameLst></p:cBhvr><p:tavLst><p:tav tm="0"><p:val><p:strVal val="$from"/></p:val></p:tav><p:tav tm="100000"><p:val><p:strVal val="$to"/></p:val></p:tav></p:tavLst></p:anim>';
      sb.write('<p:par><p:cTn id="${id++}" presetID="$preset" presetClass="entr" presetSubtype="$sub" fill="hold" ${a.effect == 'fly' || a.effect == 'wipe' ? 'grpId="0" ' : ''}nodeType="${i == 0 && !auto ? 'clickEffect' : 'withEffect'}"><p:stCondLst><p:cond delay="0"/></p:stCondLst><p:childTnLst>'
          '<p:set><p:cBhvr><p:cTn id="${id++}" dur="1" fill="hold"><p:stCondLst><p:cond delay="0"/></p:stCondLst></p:cTn>$tgt<p:attrNameLst><p:attrName>style.visibility</p:attrName></p:attrNameLst></p:cBhvr><p:to><p:strVal val="visible"/></p:to></p:set>');
      switch (a.effect) {
        case 'fade':
          sb.write('<p:animEffect transition="in" filter="fade"><p:cBhvr><p:cTn id="${id++}" dur="$dur"/>$tgt</p:cBhvr></p:animEffect>');
        case 'wipe':
          sb.write('<p:animEffect transition="in" filter="wipe(down)"><p:cBhvr><p:cTn id="${id++}" dur="$dur"/>$tgt</p:cBhvr></p:animEffect>');
        case 'fly':
          sb
            ..write(anim('ppt_x', '#ppt_x', '#ppt_x'))
            ..write(anim('ppt_y', '1+#ppt_h/2', '#ppt_y'));
        case 'zoom':
          sb
            ..write(anim('ppt_w', '0', '#ppt_w'))
            ..write(anim('ppt_h', '0', '#ppt_h'));
      }
      sb.write('</p:childTnLst></p:cTn></p:par>');
    }
    sb.write('</p:childTnLst></p:cTn></p:par></p:childTnLst></p:cTn></p:par>');
  }
  final bld = [for (final a in l) if (a.effect == 'fly' || a.effect == 'wipe') '<p:bldP spid="${a.shape}" grpId="0"/>'].toSet().join();
  final e = pEl('<p:timing><p:tnLst><p:par><p:cTn id="1" dur="indefinite" restart="never" nodeType="tmRoot"><p:childTnLst><p:seq concurrent="1" nextAc="seek"><p:cTn id="2" dur="indefinite" nodeType="mainSeq"><p:childTnLst>$sb</p:childTnLst></p:cTn>'
      '<p:prevCondLst><p:cond evt="onPrev" delay="0"><p:tgtEl><p:sldTgt/></p:tgtEl></p:cond></p:prevCondLst><p:nextCondLst><p:cond evt="onNext" delay="0"><p:tgtEl><p:sldTgt/></p:tgtEl></p:cond></p:nextCondLst></p:seq></p:childTnLst></p:cTn></p:par></p:tnLst>${bld.isEmpty ? '' : '<p:bldLst>$bld</p:bldLst>'}</p:timing>');
  final ext = child(slide, 'extLst');
  ext == null ? slide.children.add(e) : slide.children.insert(slide.children.indexOf(ext), e);
}

// ───────────── التذييل ورقم الشريحة ─────────────

/// رقم الشريحة والتاريخ والنص أسفل الشرائح (null = بلا). يأخذ مكانه من التخطيط إن وُجد فيه.
void setSlideFooter(PptxPkg pkg, String slidePath, {required bool number, String? date, String? footer}) {
  final slide = pkg.xml(slidePath)!.rootElement, tree = treeOf(slide);
  for (final sp in elems(tree, 'sp').where((s) => const {'sldNum', 'dt', 'ftr'}.contains(elems(s, 'ph').firstOrNull?.getAttribute('type'))).toList()) {
    sp.parent!.children.remove(sp);
  }
  final layout = pkg.layoutOf(slidePath), l = layout == null ? null : pkg.xml(layout)?.rootElement, m = layout == null ? null : pkg.masterOf(layout), mas = m == null ? null : pkg.xml(m)?.rootElement;
  final (w, h) = pkg.size;
  for (final (type, on, x, body) in [
    ('dt', date != null, 0.05, '<a:r><a:rPr lang="ar-IQ"/><a:t>${xmlEsc(date ?? '')}</a:t></a:r>'),
    ('ftr', footer != null, 0.33, '<a:r><a:rPr lang="ar-IQ"/><a:t>${xmlEsc(footer ?? '')}</a:t></a:r>'),
    ('sldNum', number, 0.72, '<a:fld id="{B6F15528-21DE-4FAA-801E-634DDDAF4B2B}" type="slidenum"><a:rPr lang="ar-IQ"/><a:t>‹#›</a:t></a:fld>'),
  ]) {
    if (!on) continue;
    final src = [l, mas].whereType<XmlElement>().expand((r) => elems(r, 'ph')).where((p) => p.getAttribute('type') == type).firstOrNull, id = _nextId(slide), ar = type == 'ftr' && isRtlText(footer!);
    tree.children.add(pEl('<p:sp><p:nvSpPr><p:cNvPr id="$id" name="$type $id"/><p:cNvSpPr><a:spLocks noGrp="1"/></p:cNvSpPr><p:nvPr><p:ph type="$type"${src?.getAttribute('sz') == null ? '' : ' sz="${src!.getAttribute('sz')}"'}${src?.getAttribute('idx') == null ? '' : ' idx="${src!.getAttribute('idx')}"'}/></p:nvPr></p:nvSpPr>'
        '<p:spPr>${src != null ? '' : '${_xfrm(PBox(w * x, h * 0.92, w * 0.24, h * 0.06))}<a:prstGeom prst="rect"><a:avLst/></a:prstGeom>'}</p:spPr><p:txBody><a:bodyPr/><a:lstStyle/><a:p>${ar ? '<a:pPr rtl="1"/>' : ''}$body</a:p></p:txBody></p:sp>'));
  }
}

// ───────────── بحث واستبدال ─────────────

/// (الشريحة، الشكل، البداية، النهاية) لكل موضع. الجداول والمجموعات مشمولة.
List<(int, XmlElement, int, int)> findSlides(PptxPkg pkg, String q, {bool matchCase = false}) {
  if (q.isEmpty) return const [];
  final out = <(int, XmlElement, int, int)>[];
  for (final (i, s) in pkg.slides.indexed) {
    for (final b in elems(pkg.xml(s.path)!, 'txBody')) {
      final t = matchCase ? bodyText(b) : bodyText(b).toLowerCase(), k = matchCase ? q : q.toLowerCase();
      for (var a = t.indexOf(k); a >= 0; a = t.indexOf(k, a + k.length)) {
        out.add((i, b, a, a + k.length));
      }
    }
  }
  return out;
}

int replaceInSlides(PptxPkg pkg, String q, String to, {bool matchCase = false}) {
  var n = 0;
  final hits = findSlides(pkg, q, matchCase: matchCase);
  // من الآخر حتى لا تتحرك المواضع
  for (final (_, b, x, y) in hits.reversed) {
    replaceBodyText(b, bodyText(b).replaceRange(x, y, to));
    n++;
  }
  return n;
}

/// نص كل الشرائح مخطّطاً: العنوان ثم النقاط ثم الملاحظات.
String slidesOutline(PptxPkg pkg) {
  final sb = StringBuffer(), rd = SlideReader(pkg);
  for (var i = 0; i < pkg.slides.length; i++) {
    sb.writeln('═══ شريحة ${i + 1} ═══');
    void walk(PShape s) {
      if (s.fixed) return;
      for (final c in s.children) {
        walk(c);
      }
      for (final r in s.table?.rows ?? const <List<PCell>>[]) {
        sb.writeln([for (final c in r) if (!c.covered) [for (final p in c.text.paras) p.text].join(' ')].join('\t'));
      }
      for (final p in s.text?.paras ?? const <PPara>[]) {
        if (p.text.trim().isNotEmpty) sb.writeln('${'  ' * p.level}${p.bullet == null ? '' : '${p.bullet} '}${p.text}');
      }
    }

    rd.read(i).shapes.forEach(walk);
    final n = pkg.notesText(i).trim();
    if (n.isNotEmpty) sb.writeln('[ملاحظات] $n');
    sb.writeln();
  }
  return '$sb';
}

// ───────────── أدوات المحرر ─────────────

/// نسخة من خصائص الحرف قبل الموضع [at] (للكتابة القادمة ونسخ التنسيق).
XmlElement runPropsAt(XmlElement body, int at) {
  var pos = 0;
  for (final p in _read(body)) {
    final len = p.runs.fold(0, (a, r) => a + r.text.length);
    if (at <= pos + len) {
      var x = pos;
      XmlElement? s;
      for (final r in p.runs) {
        if (x < at || s == null) s = r.rPr;
        x += r.text.length;
      }
      s ??= p.end == null ? null : _named(p.end!, 'a:rPr');
      return s?.copy() ?? pEl('<a:rPr lang="ar-IQ"/>');
    }
    pos += len + 1;
  }
  return pEl('<a:rPr lang="ar-IQ"/>');
}

/// قطع النص بين الموضعين بتنسيقها (للنسخ).
List<(String, XmlElement?)> copyRuns(XmlElement body, int a, int b) {
  final out = <(String, XmlElement?)>[], ps = _read(body);
  var pos = 0;
  for (final (i, p) in ps.indexed) {
    if (i > 0 && pos > a && pos <= b) out.add(('\n', null));
    for (final r in p.runs) {
      final x = math.max(a, pos), y = math.min(b, pos + r.text.length);
      if (y > x && r.fld == null) out.add((r.text.substring(x - pos, y - pos), r.rPr?.copy()));
      pos += r.text.length;
    }
    pos++;
  }
  return out;
}

/// يضع خصائص حروف كاملة بين الموضعين (لصق بتنسيقه، ونسخ التنسيق).
void setRunProps(XmlElement body, int a, int b, XmlElement? props) {
  if (b <= a) return;
  final ps = _read(body);
  _each(ps, a, b, (p, r) => r.rPr = props?.copy());
  _write(body, _merge(ps));
}

/// خصائص الفقرة عند الموضع.
XmlElement? paraPropsAt(XmlElement body, int at) {
  var pos = 0;
  for (final p in _read(body)) {
    final len = p.runs.fold(0, (a, r) => a + r.text.length);
    if (at <= pos + len) return p.pPr?.copy();
    pos += len + 1;
  }
  return null;
}

/// يضيف رابطاً (أو يزيله إذا [url] فارغ) لما بين الموضعين.
void linkRuns(PptxPkg pkg, String slidePath, XmlElement body, int a, int b, String url) {
  final rid = url.isEmpty ? null : pkg.addRel(slidePath, '$_rel/hyperlink', url, external: true);
  styleBody(body, a, b, (r) {
    _dropNames(r, {'hlinkClick'});
    if (rid != null) putOrdered(r, pEl('<a:hlinkClick r:id="$rid"/>'), _rPrOrder);
  });
}

void insertField(XmlElement body, int at, String type, String shown) {
  final ps = _read(body);
  var pos = 0;
  for (final p in ps) {
    final len = p.runs.fold(0, (a, r) => a + r.text.length);
    if (at <= pos + len) {
      final out = <_R>[], props = runPropsAt(body, at);
      final f = _R(fieldChar, props, pEl('<a:fld id="{B6F15528-21DE-4FAA-801E-634DDDAF4B2B}" type="$type"><a:t>${xmlEsc(shown)}</a:t></a:fld>'));
      var x = pos, done = false;
      for (final r in p.runs) {
        final y = x + r.text.length;
        if (!done && at <= y) {
          if (at > x) out.add(_R(r.text.substring(0, at - x), r.rPr?.copy(), at == y ? r.fld : null));
          out.add(f);
          if (at < y) out.add(_R(r.text.substring(at - x), r.rPr?.copy(), at == x ? r.fld : null));
          done = true;
        } else {
          out.add(r);
        }
        x = y;
      }
      if (!done) out.add(f);
      p.runs = out;
      break;
    }
    pos += len + 1;
  }
  _write(body, ps);
}

/// حدّ العمود [c] يتحرك [d] نقطة: يكبر ويصغر الذي بعده (والعمود الأخير يغيّر عرض الجدول).
void tableColResize(XmlElement frame, int c, double d) {
  final cols = elems(frame, 'gridCol').toList(), x = child(frame, 'xfrm'), e = x == null ? null : child(x, 'ext');
  double w(XmlElement c) => double.tryParse(c.getAttribute('w') ?? '') ?? 0;
  final total = double.tryParse(e?.getAttribute('cx') ?? '') ?? 0, sum = cols.fold(0.0, (a, c) => a + w(c));
  if (total > 0 && sum > 0) {
    for (final k in cols) {
      k.setAttribute('w', '${(w(k) * total / sum).round()}');
    }
  }
  const min = 12.0 * emu;
  final last = c == cols.length - 1, by = (d * emu).clamp(min - w(cols[c]), last ? 1e12 : w(cols[c + 1]) - min).toDouble();
  cols[c].setAttribute('w', '${(w(cols[c]) + by).round()}');
  if (last) {
    e?.setAttribute('cx', '${(total + by).round()}');
  } else {
    cols[c + 1].setAttribute('w', '${(w(cols[c + 1]) - by).round()}');
  }
}

void tableRowResize(XmlElement frame, int r, double height) {
  final tr = _trs(elems(frame, 'tbl').first)[r], was = double.tryParse(tr.getAttribute('h') ?? '') ?? 0, now = math.max(8, height) * emu;
  tr.setAttribute('h', '${now.round()}');
  _grow(frame, h: now - was);
}

/// صفوف أو أعمدة متساوية.
void tableEven(XmlElement frame, {required bool rows}) {
  final l = rows ? _trs(elems(frame, 'tbl').first) : elems(frame, 'gridCol').toList(), a = rows ? 'h' : 'w';
  final sum = l.fold(0.0, (s, e) => s + (double.tryParse(e.getAttribute(a) ?? '') ?? 0));
  for (final e in l) {
    e.setAttribute(a, '${(sum / l.length).round()}');
  }
}

// ───────────── من ملف إلى ملف ─────────────

/// ينقل جزءاً وكل ما يتبعه من [src] إلى [to] بأسماء جديدة. [seen] ما نُقل. يرجع مساره الجديد.
String _import(PptxPkg src, PptxPkg to, String part, Map<String, String> seen) {
  final have = seen[part];
  if (have != null) return have;
  final slash = part.lastIndexOf('/'), dir = part.substring(0, slash), file = part.substring(slash + 1), dot = file.lastIndexOf('.'), ext = file.substring(dot + 1), stem = file.substring(0, dot).replaceAll(RegExp(r'\d+$'), '');
  final path = to.freeName(dir, stem.isEmpty ? 'part' : stem, ext);
  seen[part] = path;
  to.parts[path] = Uint8List(0);
  final x = ext == 'xml' ? src.xml(part) : null;
  final type = src.typeOf(part);
  if (type != null) to.ensureOverride(path, type);
  if (type == null && ext != 'xml') to.ensureDefault(ext, src.defaultType(ext) ?? 'application/octet-stream');
  final names = <String, String>{};
  for (final r in src.relMap(part).entries) {
    final (kind, target, external) = r.value;
    if (external) {
      names[r.key] = to.addRel(path, kind, target, external: true);
      continue;
    }
    final t = src.target(part, r.key);
    if (t == null || !src.has(t) || kind.endsWith('/comments') || kind.endsWith('/notesMaster')) continue;
    names[r.key] = to.addRel(path, kind, '/${_import(src, to, t, seen)}');
  }
  if (x == null) {
    to.parts[path] = src.parts[part]!;
  } else {
    final c = x.copy();
    for (final e in c.descendants.whereType<XmlElement>()) {
      for (final a in e.attributes) {
        if (a.name.namespaceUri == _rel || a.name.prefix == 'r') a.value = names[a.value] ?? a.value;
      }
    }
    to.setXml(path, c);
  }
  return path;
}

/// يضيف الشريحة [i] من ملف آخر في الموضع [at]. [keepLook] بقالبها الأصلي، وإلا بقالب الملف الحالي (أقرب تخطيط).
void importSlide(PptxPkg to, PptxPkg src, int i, int at, {required bool keepLook, required Map<String, String> seen}) {
  final part = src.slides[i].path, layout = src.layoutOf(part);
  if (!keepLook && layout != null) {
    final root = src.xml(layout)!.rootElement, type = root.getAttribute('type'), name = child(root, 'cSld')?.getAttribute('name');
    final l = to.layouts;
    seen[layout] = (l.where((x) => x.$3 == type && type != null).firstOrNull ?? l.where((x) => x.$2 == name).firstOrNull ?? l.where((x) => x.$3 == 'titleOnly' || x.$3 == 'blank').firstOrNull ?? l.first).$1;
  }
  final masters = {...seen.keys.where((k) => k.startsWith('ppt/slideMasters/'))};
  final path = _import(src, to, part, seen);
  seen.remove(part);
  // الملاحظات تتبع شريحتها: لا تُعاد نفسها إذا أُضيفت الشريحة مرتين
  seen.removeWhere((k, _) => k.startsWith('ppt/notesSlides/'));
  to.linkSlide(path, at);
  for (final m in seen.keys.where((k) => k.startsWith('ppt/slideMasters/') && !masters.contains(k)).toList()) {
    to.linkMaster(seen[m]!);
  }
}

/// ينسخ أشكالاً من ملف آخر (الصور والرسوم معها).
XmlElement importShape(PptxPkg to, String toSlide, PptxPkg src, String srcSlide, XmlElement el) {
  final e = _detach(el), slide = to.xml(toSlide)!.rootElement, seen = <String, String>{};
  var id = _nextId(slide);
  for (final c in elems(e, 'cNvPr')) {
    c.setAttribute('id', '${id++}');
  }
  final rels = src.relMap(srcSlide), done = <String, String>{};
  for (final x in [e, ...e.descendants.whereType<XmlElement>()]) {
    for (final a in x.attributes.where((a) => a.name.prefix == 'r')) {
      final r = rels[a.value];
      if (r == null) continue;
      final t = r.$3 ? null : src.target(srcSlide, a.value);
      if (!r.$3 && (t == null || !src.has(t))) continue;
      a.value = done[a.value] ??= to.addRel(toSlide, r.$1, r.$3 ? r.$2 : '/${_import(src, to, t!, seen)}', external: r.$3);
    }
  }
  treeOf(slide).children.add(e);
  return e;
}

/// ملف جديد فيه الشرائح [keep] فقط بترتيبها.
Uint8List extractSlides(Uint8List bytes, List<int> keep) {
  final pkg = PptxPkg(bytes), n = pkg.slides.length;
  for (var i = n - 1; i >= 0; i--) {
    if (!keep.contains(i)) pkg.removeSlide(i);
  }
  return saveDeckAs(pkg, 'pptx');
}

Uint8List mergeDecks(List<Uint8List> files, {bool keepLook = true}) {
  final to = PptxPkg(files.first);
  for (final f in files.skip(1)) {
    final src = PptxPkg(f), seen = <String, String>{};
    for (var i = 0; i < src.slides.length; i++) {
      importSlide(to, src, i, to.slides.length, keepLook: keepLook, seen: seen);
    }
  }
  return saveDeckAs(to, 'pptx');
}

/// نفس العرض كـ«عرض شرائح» (ppsx يفتح ملء الشاشة) أو قالب (potx).
Uint8List saveDeckAs(PptxPkg pkg, String ext) {
  const base = 'application/vnd.openxmlformats-officedocument.presentationml';
  void type(String t) => pkg
    ..removeOverride(pkg.main)
    ..ensureOverride(pkg.main, '$base.$t.main+xml');
  // وحدات الماكرو لا تُحفظ في ملف pptx
  for (final p in pkg.parts.keys.where((k) => k.contains('vbaProject') || k.contains('vbaData')).toList()) {
    pkg.parts.remove(p);
    pkg.forgetPart(p);
    pkg.removeOverride(p);
    pkg.rels(pkg.main).rootElement.children.removeWhere((e) => e is XmlElement && (e.getAttribute('Target') ?? '').endsWith(p.split('/').last));
  }
  pkg.prune();
  type(switch (ext) { 'ppsx' => 'slideshow', 'potx' => 'template', _ => 'presentation' });
  final b = pkg.save();
  type('presentation');
  return b;
}

// ───────────── التعليقات ─────────────

typedef SlideComment = ({String author, String text, DateTime? date, XmlElement el});

List<SlideComment> slideComments(PptxPkg pkg, String slidePath) {
  final p = pkg.related(slidePath, 'comments');
  if (p == null || !pkg.has(p)) return const [];
  final names = {for (final a in _authors(pkg)?.childElements ?? const <XmlElement>[]) a.getAttribute('id'): a.getAttribute('name') ?? ''};
  return [
    for (final c in elems(pkg.xml(p)!, 'cm')) (author: names[c.getAttribute('authorId')] ?? '', text: child(c, 'text')?.innerText ?? '', date: DateTime.tryParse(c.getAttribute('dt') ?? ''), el: c),
  ];
}

XmlElement? _authors(PptxPkg pkg) {
  final p = pkg.related(pkg.main, 'commentAuthors');
  return p == null || !pkg.has(p) ? null : pkg.xml(p)!.rootElement;
}

void _part(PptxPkg pkg, String path, String xml, String type) {
  pkg.parts[path] = Uint8List(0);
  pkg.setXml(path, XmlDocument.parse('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>$xml'));
  pkg.ensureOverride(path, 'application/vnd.openxmlformats-officedocument.presentationml.$type+xml');
}

void addSlideComment(PptxPkg pkg, String slidePath, String author, String text) {
  var list = _authors(pkg);
  if (list == null) {
    _part(pkg, 'ppt/commentAuthors.xml', '<p:cmAuthorLst xmlns:a="$nsA" xmlns:r="$nsR" xmlns:p="$nsP"/>', 'commentAuthors');
    pkg.addRel(pkg.main, '$_rel/commentAuthors', 'commentAuthors.xml');
    list = _authors(pkg)!;
  }
  var a = list.childElements.where((e) => e.getAttribute('name') == author).firstOrNull;
  if (a == null) {
    final id = list.childElements.fold(-1, (m, e) => math.max(m, int.tryParse(e.getAttribute('id') ?? '') ?? 0)) + 1;
    a = pEl('<p:cmAuthor id="$id" name="${xmlEsc(author)}" initials="${xmlEsc(author.isEmpty ? '' : author.substring(0, 1))}" lastIdx="0" clrIdx="$id"/>');
    list.children.add(a);
  }
  var p = pkg.related(slidePath, 'comments');
  if (p == null || !pkg.has(p)) {
    p = pkg.freeName('ppt/comments', 'comment', 'xml');
    _part(pkg, p, '<p:cmLst xmlns:a="$nsA" xmlns:r="$nsR" xmlns:p="$nsP"/>', 'comments');
    pkg.addRel(slidePath, '$_rel/comments', '../comments/${p.split('/').last}');
  }
  final idx = (int.tryParse(a.getAttribute('lastIdx') ?? '') ?? 0) + 1;
  a.setAttribute('lastIdx', '$idx');
  final now = DateTime.now().toIso8601String().split('.').first;
  pkg.xml(p)!.rootElement.children.add(pEl('<p:cm authorId="${a.getAttribute('id')}" dt="$now.000" idx="$idx"><p:pos x="10" y="10"/><p:text>${xmlEsc(text)}</p:text></p:cm>'));
}

/// (كلمات، حروف) كل نصوص الشرائح.
(int, int) countSlideWords(PptxPkg pkg) {
  final t = [for (final s in pkg.slides) for (final b in elems(pkg.xml(s.path)!, 'txBody')) bodyText(b)].join('\n');
  return (RegExp(r'\S+').allMatches(t).length, t.replaceAll(RegExp(r'\s'), '').length);
}

/// يبدّل تخطيط الشريحة: كل خانة فيها نص تأخذ الخانة المقابلة ومكانها، والفارغة القديمة تُحذف، والناقصة تُضاف.
void applyLayout(PptxPkg pkg, int i, String layout) {
  final path = pkg.slides[i].path, slide = pkg.xml(path)!.rootElement, tree = treeOf(slide), now = SlideReader(pkg).read(i);
  XmlElement ph(XmlElement e) => elems(e, 'ph').first;
  String kind(XmlElement p) => switch (p.getAttribute('type')) { 'title' || 'ctrTitle' => 'title', 'dt' || 'ftr' || 'sldNum' => 'foot', 'pic' => 'pic', _ => 'body' };
  final to = [for (final sp in elems(pkg.xml(layout)!.rootElement, 'sp')) if (elems(sp, 'ph').isNotEmpty && kind(ph(sp)) != 'foot') sp];
  final free = [...to];
  void take(XmlElement e, XmlElement l) {
    final p = ph(e), q = ph(l);
    for (final a in ['type', 'idx', 'sz', 'orient']) {
      _attr(p, a, q.getAttribute(a));
    }
    final pr = child(e, 'spPr');
    if (pr != null) _dropNames(pr, {'xfrm'});
    free.remove(l);
  }

  final mine = [for (final s in now.shapes) if (!s.fixed && s.ph != null && kind(ph(s.el)) != 'foot') s];
  final full = mine.where((s) => !(s.text?.isEmpty ?? true) || s.kind != PKind.shape).toList();
  for (final s in mine.where((s) => !full.contains(s))) {
    s.el.parent?.children.remove(s.el);
  }
  final rest = <PShape>[];
  for (final s in full) {
    final l = free.where((x) => kind(ph(x)) == kind(ph(s.el))).firstOrNull ?? (kind(ph(s.el)) == 'title' ? null : free.where((x) => kind(ph(x)) == 'body').firstOrNull);
    l == null ? rest.add(s) : take(s.el, l);
  }
  // بلا مقابل: يبقى بمكانه وشكله
  for (final s in rest) {
    setBox(s.el, s.box);
  }
  pkg.setLayout(i, layout);
  for (final l in free) {
    final id = _nextId(slide), p = ph(l), n = elems(l, 'cNvPr').firstOrNull?.getAttribute('name') ?? 'خانة $id';
    String a(String k) => p.getAttribute(k) == null ? '' : ' $k="${p.getAttribute(k)}"';
    tree.children.add(pEl('<p:sp><p:nvSpPr><p:cNvPr id="$id" name="${xmlEsc(n)}"/><p:cNvSpPr><a:spLocks noGrp="1"/></p:cNvSpPr><p:nvPr><p:ph${a('type')}${a('sz')}${a('idx')}/></p:nvPr></p:nvSpPr><p:spPr/><p:txBody><a:bodyPr/><a:lstStyle/><a:p><a:endParaRPr lang="ar-IQ"/></a:p></p:txBody></p:sp>'));
  }
}
