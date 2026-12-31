import 'dart:math' as math;
import 'dart:typed_data';

import 'package:xml/xml.dart';

import '../draw/chart_draw.dart' show ChartModel;
import '../excel/sheet_objects.dart' show chartOf;
import '../word/docx_pkg.dart';
import '../word/numbering.dart' show bulletText, numberText;
import 'pptx_pkg.dart';

/// الشريحة كما تظهر: كل شكل بمكانه ولونه ونصه بعد جمع ما يرثه من التخطيط والقالب والسمة. المقاسات بالنقاط.

class PColor {
  const PColor(this.hex, [this.alpha = 1]);
  final String hex;
  final double alpha;
}

class PFill {
  const PFill.solid(PColor this.color)
      : stops = const [],
        angle = 0,
        image = null,
        radial = false;
  const PFill.gradient(this.stops, this.angle, {this.radial = false})
      : color = null,
        image = null;
  const PFill.picture(Uint8List this.image)
      : color = null,
        stops = const [],
        angle = 0,
        radial = false;
  final PColor? color;
  final List<(double, PColor)> stops;
  final double angle;
  final bool radial;
  final Uint8List? image;
}

class PLine {
  const PLine(this.color, this.width, {this.dash = 'solid', this.head = 'none', this.tail = 'none'});
  final PColor color;
  final double width;

  /// solid، dash، dot، dashDot، lgDash… وشكل الرأس والذيل: none، triangle، arrow، oval…
  final String dash, head, tail;
}

class PBox {
  const PBox(this.x, this.y, this.w, this.h, {this.rot = 0, this.flipH = false, this.flipV = false});
  final double x, y, w, h, rot;
  final bool flipH, flipV;
  double get cx => x + w / 2;
  double get cy => y + h / 2;

  /// هل النقطة داخل الشكل (مع دورانه)، بهامش [pad].
  bool hit(double px, double py, [double pad = 0]) {
    final a = -rot * math.pi / 180, dx = px - cx, dy = py - cy;
    final u = dx * math.cos(a) - dy * math.sin(a), v = dx * math.sin(a) + dy * math.cos(a);
    return u.abs() <= w / 2 + pad && v.abs() <= h / 2 + pad;
  }
}

class PRun {
  PRun(this.text, {this.bold = false, this.italic = false, this.underline = false, this.strike = false, this.size = 18, this.color = const PColor('000000'), this.font, this.fontCs, this.highlight, this.baseline = 0, this.spacing = 0, this.link, this.field});
  final String text;
  final bool bold, italic, underline, strike;
  final double size, baseline, spacing;
  final PColor color;

  /// خط اللاتيني وخط العربي.
  final String? font, fontCs, highlight, link;

  /// slidenum أو datetime…
  final String? field;
}

class PPara {
  PPara(this.runs, {this.align = 'l', this.rtl = false, this.level = 0, this.marL = 0, this.indent = 0, this.before = 0, this.after = 0, this.line = 1, this.exact, this.bullet, this.bulletColor, this.bulletFont, this.bulletSize = 1, this.endSize = 18});
  final List<PRun> runs;

  /// l، r، ctr، just (يسار ويمين فعليان).
  final String align;
  final bool rtl;
  final int level;

  /// المسافات بالنقاط من جهة بداية السطر.
  final double marL, indent, before, after, line, bulletSize, endSize;
  final double? exact;
  final String? bullet, bulletFont;
  final PColor? bulletColor;
  String get text => [for (final r in runs) r.text].join();
}

class PText {
  PText(this.paras, {this.anchor = 't', this.left = 7.2, this.right = 7.2, this.top = 3.6, this.bottom = 3.6, this.wrap = true, this.vert = 'horz', this.fit = 'none', this.scale = 1, this.columns = 1, this.center = false});
  final List<PPara> paras;

  /// t، ctr، b.
  final String anchor, vert;
  final double left, right, top, bottom, scale;
  final bool wrap, center;

  /// none، norm (يصغر النص)، shape (يكبر الشكل).
  final String fit;
  final int columns;
  bool get isEmpty => paras.every((p) => p.text.trim().isEmpty);
}

class PCell {
  PCell(this.text, {this.fill, this.span = 1, this.rows = 1, this.covered = false, this.left, this.right, this.top, this.bottom, required this.el});
  final PText text;
  final PFill? fill;
  final int span, rows;

  /// مغطاة بخلية مدمجة.
  final bool covered;
  final PLine? left, right, top, bottom;
  final XmlElement el;
}

class PTable {
  PTable(this.cols, this.heights, this.rows, {this.rtl = false});
  final List<double> cols, heights;
  final List<List<PCell>> rows;
  final bool rtl;
}

enum PKind { shape, picture, table, chart, line, group, other }

class PShape {
  PShape({required this.kind, required this.el, required this.id, required this.name, required this.box, this.geom = 'rect', this.adj = const {}, this.path = const [], this.fill, this.line, this.text, this.image, this.crop = (0, 0, 0, 0), this.table, this.chart, this.children = const [], this.ph, this.phIdx, this.fixed = false, this.shadow = false, this.label = ''});
  final PKind kind;

  /// عنصر XML في الشريحة (للتعديل).
  final XmlElement el;
  final int id;
  final String name, geom, label;
  final PBox box;
  final Map<String, double> adj;

  /// رسم حر: نقاط الأوامر على مربع 1×1: m/l/c/z.
  final List<(String, List<double>)> path;
  final PFill? fill;
  final PLine? line;
  final PText? text;
  final Uint8List? image;

  /// قصّ الصورة (يسار، أعلى، يمين، أسفل) كنسب.
  final (double, double, double, double) crop;
  final PTable? table;
  final ChartModel? chart;
  final List<PShape> children;

  /// نوع الخانة (title، body، ctrTitle…) ورقمها.
  final String? ph, phIdx;

  /// من التخطيط أو القالب: لا يُحرَّك من الشريحة.
  final bool fixed;
  final bool shadow;
}

class PSlide {
  PSlide(this.path, this.shapes, this.background, {this.hidden = false});
  final String path;
  final List<PShape> shapes;
  final PFill background;
  final bool hidden;
}

typedef _Src = XmlElement? Function(int level);

class SlideReader {
  SlideReader(this.pkg);
  final PptxPkg pkg;
  final _themes = <String, Map<String, String>>{};
  final _fonts = <String, Map<String, String>>{};

  // سياق الشريحة الحالية
  Map<String, String> _theme = const {}, _font = const {}, _map = const {};
  String _part = '';
  int _number = 1;
  XmlElement? _themeEl;

  PSlide read(int i) => readPath(pkg.slides[i].path, i + 1, hidden: pkg.hidden(i));

  PSlide readPath(String path, int number, {bool hidden = false, bool layoutOnly = false}) {
    final layout = layoutOnly ? path : pkg.layoutOf(path), master = layout == null ? null : pkg.masterOf(layout);
    _number = number;
    _useTheme(master);
    final slide = pkg.xml(path)!.rootElement, lay = layout == null ? null : pkg.xml(layout)?.rootElement, mas = master == null ? null : pkg.xml(master)?.rootElement;
    final clr = mas == null ? null : child(mas, 'clrMap'), over = [slide, if (lay != null) lay].map((e) => elems(e, 'overrideClrMapping').firstOrNull).whereType<XmlElement>().firstOrNull;
    _map = {for (final a in (over ?? clr)?.attributes ?? const <XmlAttribute>[]) a.name.local: a.value};
    final out = <PShape>[];
    // أشكال القالب والتخطيط خلف الشريحة (بلا خاناتها)
    final showLay = slide.getAttribute('showMasterSp') != '0', showMas = showLay && lay?.getAttribute('showMasterSp') != '0';
    if (mas != null && showMas) {
      _part = master!;
      out.addAll(_tree(mas, null, null, fixed: true));
    }
    if (lay != null && showLay && !layoutOnly) {
      _part = layout!;
      out.addAll(_tree(lay, null, mas, fixed: true));
    }
    _part = path;
    out.addAll(_tree(slide, layoutOnly ? null : lay, mas, fixed: false));
    PFill? bg;
    for (final (e, p) in [(slide, path), (lay, layout), (mas, master)]) {
      if (e == null || bg != null) continue;
      final b = child(child(e, 'cSld') ?? e, 'bg');
      if (b == null) continue;
      _part = p!;
      final pr = child(b, 'bgPr'), ref = child(b, 'bgRef');
      bg = pr != null ? _fill(pr) : (ref == null ? null : _bgRef(ref));
    }
    return PSlide(path, out, bg ?? const PFill.solid(PColor('FFFFFF')), hidden: hidden);
  }

  void _useTheme(String? master) {
    final path = master == null ? null : pkg.related(master, 'theme');
    if (path == null || !pkg.has(path)) {
      _theme = const {'lt1': 'FFFFFF', 'dk1': '000000', 'lt2': 'E7E6E6', 'dk2': '44546A', 'accent1': '4472C4', 'accent2': 'ED7D31', 'accent3': 'A5A5A5', 'accent4': 'FFC000', 'accent5': '5B9BD5', 'accent6': '70AD47', 'hlink': '0563C1', 'folHlink': '954F72'};
      _font = const {};
      _themeEl = null;
      return;
    }
    final root = pkg.xml(path)!.rootElement;
    _themeEl = root;
    _theme = _themes[path] ??= {
      for (final e in elems(root, 'clrScheme').firstOrNull?.childElements ?? const <XmlElement>[])
        if (e.childElements.firstOrNull case final c?) e.localName: (c.getAttribute('lastClr') ?? c.getAttribute('val') ?? '000000').toUpperCase(),
    };
    _font = _fonts[path] ??= {
      for (final (k, n) in const [('mj', 'majorFont'), ('mn', 'minorFont')])
        if (elems(root, n).firstOrNull case final f?) ...{
          '+$k-lt': child(f, 'latin')?.getAttribute('typeface') ?? '',
          '+$k-cs': [child(f, 'cs')?.getAttribute('typeface') ?? '', for (final x in f.childElements.where((x) => x.localName == 'font' && x.getAttribute('script') == 'Arab')) x.getAttribute('typeface') ?? ''].firstWhere((s) => s.isNotEmpty, orElse: () => ''),
        },
    };
  }

  /// ألوان السمة بترتيب إكسل (للرسوم البيانية).
  List<String> get themeColors => [for (final k in const ['lt1', 'dk1', 'lt2', 'dk2', 'accent1', 'accent2', 'accent3', 'accent4', 'accent5', 'accent6', 'hlink', 'folHlink']) _theme[k] ?? '000000'];

  // ───────── الألوان والتعبئة ─────────

  static const _named = {'black': '000000', 'white': 'FFFFFF', 'red': 'FF0000', 'green': '008000', 'blue': '0000FF', 'yellow': 'FFFF00', 'gray': '808080', 'orange': 'FFA500', 'navy': '000080', 'silver': 'C0C0C0', 'maroon': '800000', 'purple': '800080', 'teal': '008080', 'cyan': '00FFFF', 'magenta': 'FF00FF'};

  /// أول لون داخل [e].
  PColor? _color(XmlElement? e, [PColor? ph]) {
    final c = e?.childElements.where((x) => x.localName.endsWith('Clr')).firstOrNull;
    if (c == null) return null;
    String hex;
    final v = c.getAttribute('val') ?? '';
    switch (c.localName) {
      case 'srgbClr':
        hex = v.toUpperCase();
      case 'schemeClr':
        if (v == 'phClr') {
          hex = ph?.hex ?? '000000';
        } else {
          final k = _map[v] ?? const {'bg1': 'lt1', 'tx1': 'dk1', 'bg2': 'lt2', 'tx2': 'dk2'}[v] ?? v;
          hex = _theme[k] ?? '000000';
        }
      case 'sysClr':
        hex = (c.getAttribute('lastClr') ?? (v == 'window' ? 'FFFFFF' : '000000')).toUpperCase();
      case 'prstClr':
        hex = _named[v] ?? '000000';
      case 'scrgbClr':
        int p(String a) => ((double.tryParse(c.getAttribute(a) ?? '') ?? 0) / 100000 * 255).round().clamp(0, 255);
        hex = [p('r'), p('g'), p('b')].map((x) => x.toRadixString(16).padLeft(2, '0')).join().toUpperCase();
      case 'hslClr':
        double p(String a, double m) => (double.tryParse(c.getAttribute(a) ?? '') ?? 0) / m;
        hex = _hsl(p('hue', 21600000), p('sat', 100000), p('lum', 100000));
      default:
        return null;
    }
    if (hex.length != 6) hex = '000000';
    var alpha = ph != null && v == 'phClr' ? ph.alpha : 1.0;
    for (final m in c.childElements) {
      final x = (double.tryParse(m.getAttribute('val') ?? '') ?? 100000) / 100000;
      if (m.localName == 'alpha') {
        alpha = x;
        continue;
      }
      final n = int.parse(hex, radix: 16);
      var r = (n >> 16) / 255, g = ((n >> 8) & 255) / 255, b = (n & 255) / 255;
      if (m.localName == 'shade' || m.localName == 'tint') {
        double lin(double v) => v <= 0.04045 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
        double back(double v) => (v <= 0.0031308 ? v * 12.92 : 1.055 * math.pow(v, 1 / 2.4) - 0.055).clamp(0, 1).toDouble();
        final f = m.localName == 'shade' ? (double v) => back(lin(v) * x) : (double v) => back(lin(v) * x + (1 - x));
        (r, g, b) = (f(r), f(g), f(b));
        hex = [r, g, b].map((v) => (v * 255).round().toRadixString(16).padLeft(2, '0')).join().toUpperCase();
        continue;
      }
      var (h, s, l) = _toHsl(r, g, b);
      switch (m.localName) {
        case 'lumMod':
          l *= x;
        case 'lumOff':
          l += x;
        case 'satMod':
          s *= x;
        case 'satOff':
          s += x;
        case 'hueMod':
          h *= x;
        case 'inv':
          hex = [1 - r, 1 - g, 1 - b].map((v) => (v * 255).round().toRadixString(16).padLeft(2, '0')).join().toUpperCase();
          continue;
        default:
          continue;
      }
      hex = _hsl(h, s.clamp(0, 1), l.clamp(0, 1));
    }
    return PColor(hex, alpha.clamp(0, 1));
  }

  static (double, double, double) _toHsl(double r, double g, double b) {
    final mx = math.max(r, math.max(g, b)), mn = math.min(r, math.min(g, b)), l = (mx + mn) / 2, d = mx - mn;
    if (d == 0) return (0, 0, l);
    final s = l > 0.5 ? d / (2 - mx - mn) : d / (mx + mn);
    final h = mx == r ? (g - b) / d + (g < b ? 6 : 0) : (mx == g ? (b - r) / d + 2 : (r - g) / d + 4);
    return (h / 6, s, l);
  }

  static String _hsl(double h, double s, double l) {
    double hue(double p, double q, double t) {
      if (t < 0) t += 1;
      if (t > 1) t -= 1;
      if (t < 1 / 6) return p + (q - p) * 6 * t;
      if (t < 1 / 2) return q;
      if (t < 2 / 3) return p + (q - p) * (2 / 3 - t) * 6;
      return p;
    }

    final q = l < 0.5 ? l * (1 + s) : l + s - l * s, p = 2 * l - q;
    final v = s == 0 ? [l, l, l] : [hue(p, q, h + 1 / 3), hue(p, q, h), hue(p, q, h - 1 / 3)];
    return v.map((x) => (x * 255).round().clamp(0, 255).toRadixString(16).padLeft(2, '0')).join().toUpperCase();
  }

  /// تعبئة من عنصر فيه solidFill أو gradFill… ترجع null إذا لم تُذكر. noFill = [_none].
  static const _none = PFill.solid(PColor('FFFFFF', 0));
  PFill? _fill(XmlElement? pr, [PColor? ph]) {
    for (final e in pr?.childElements ?? const <XmlElement>[]) {
      switch (e.localName) {
        case 'noFill':
          return _none;
        case 'solidFill':
          final c = _color(e, ph);
          return c == null ? null : PFill.solid(c);
        case 'gradFill':
          final stops = [for (final g in elems(e, 'gs')) if (_color(g, ph) case final c?) ((double.tryParse(g.getAttribute('pos') ?? '') ?? 0) / 100000, c)]..sort((a, b) => a.$1.compareTo(b.$1));
          if (stops.isEmpty) return null;
          return PFill.gradient(stops, (double.tryParse(child(e, 'lin')?.getAttribute('ang') ?? '') ?? 5400000) / 60000, radial: child(e, 'path') != null);
        case 'blipFill':
          final d = _blip(e);
          return d == null ? null : PFill.picture(d);
        case 'pattFill':
          final f = _color(child(e, 'fgClr'), ph), b = _color(child(e, 'bgClr'), ph);
          // النقش يُعرض بلونه الوسط
          return f == null ? null : PFill.solid(b == null ? f : _mix(f, b));
        case 'grpFill':
          return null;
      }
    }
    return null;
  }

  static PColor _mix(PColor a, PColor b) {
    final x = int.parse(a.hex, radix: 16), y = int.parse(b.hex, radix: 16);
    int m(int s) => (((x >> s) & 255) + ((y >> s) & 255)) ~/ 2;
    return PColor([m(16), m(8), m(0)].map((v) => v.toRadixString(16).padLeft(2, '0')).join().toUpperCase());
  }

  Uint8List? _blip(XmlElement e) {
    final b = elems(e, 'blip').firstOrNull;
    final id = b?.attributes.where((a) => a.name.local == 'embed').firstOrNull?.value, p = pkg.target(_part, id);
    final d = p == null ? null : pkg.parts[p];
    return d == null || d.isEmpty ? null : d;
  }

  PFill? _bgRef(XmlElement ref) {
    final idx = int.tryParse(ref.getAttribute('idx') ?? '') ?? 0, c = _color(ref);
    if (idx > 1000 && _themeEl != null) {
      final l = elems(_themeEl!, 'bgFillStyleLst').firstOrNull?.childElements.toList() ?? const [];
      if (idx - 1001 < l.length) return _fill(XmlElement(XmlName('x'), const [], [l[idx - 1001].copy()]), c);
    }
    return c == null ? null : PFill.solid(c);
  }

  PFill? _styleFill(XmlElement? ref) {
    final idx = int.tryParse(ref?.getAttribute('idx') ?? '') ?? 0;
    if (idx == 0 || ref == null) return null;
    final c = _color(ref), l = _themeEl == null ? const <XmlElement>[] : elems(_themeEl!, 'fillStyleLst').firstOrNull?.childElements.toList() ?? const <XmlElement>[];
    if (idx - 1 < l.length) return _fill(XmlElement(XmlName('x'), const [], [l[idx - 1].copy()]), c);
    return c == null ? null : PFill.solid(c);
  }

  PLine? _line(XmlElement? ln, [XmlElement? ref]) {
    PColor? c;
    var w = 0.75;
    if (ref != null) {
      final idx = int.tryParse(ref.getAttribute('idx') ?? '') ?? 0;
      if (idx > 0) {
        c = _color(ref);
        final l = _themeEl == null ? const <XmlElement>[] : elems(_themeEl!, 'lnStyleLst').firstOrNull?.childElements.toList() ?? const <XmlElement>[];
        if (idx - 1 < l.length) w = (double.tryParse(l[idx - 1].getAttribute('w') ?? '') ?? 9525) / emu;
      }
    }
    if (ln != null) {
      if (child(ln, 'noFill') != null) return null;
      w = ln.getAttribute('w') == null ? w : (double.tryParse(ln.getAttribute('w')!) ?? 9525) / emu;
      final f = _fill(ln);
      c = f?.color ?? f?.stops.firstOrNull?.$2 ?? c;
    }
    if (c == null || c.alpha == 0) return null;
    return PLine(c, math.max(w, 0.25), dash: (ln == null ? null : child(ln, 'prstDash')?.getAttribute('val')) ?? 'solid', head: (ln == null ? null : child(ln, 'headEnd')?.getAttribute('type')) ?? 'none', tail: (ln == null ? null : child(ln, 'tailEnd')?.getAttribute('type')) ?? 'none');
  }

  // ───────── الأشكال ─────────

  List<PShape> _tree(XmlElement root, XmlElement? lay, XmlElement? mas, {required bool fixed}) {
    final tree = elems(root, 'spTree').firstOrNull;
    if (tree == null) return const [];
    return [for (final e in tree.childElements) if (_shape(e, lay, mas, fixed: fixed) case final s?) s];
  }

  static double _n(XmlElement? e, String a, [double or = 0]) {
    final v = double.tryParse(e?.getAttribute(a) ?? '');
    return v == null || !v.isFinite ? or : v;
  }

  static PBox? _box(XmlElement? x) {
    final off = x == null ? null : child(x, 'off'), ext = x == null ? null : child(x, 'ext');
    if (off == null || ext == null) return null;
    return PBox(_n(off, 'x') / emu, _n(off, 'y') / emu, _n(ext, 'cx') / emu, _n(ext, 'cy') / emu, rot: _n(x, 'rot') / 60000, flipH: x!.getAttribute('flipH') == '1', flipV: x.getAttribute('flipV') == '1');
  }

  /// الخانة المقابلة في التخطيط أو القالب.
  static XmlElement? _match(XmlElement? root, XmlElement? ph, {bool master = false}) {
    if (root == null || ph == null) return null;
    final type = ph.getAttribute('type') ?? 'obj', idx = ph.getAttribute('idx') ?? '0';
    final all = [for (final s in elems(root, 'sp')) if (elems(s, 'ph').firstOrNull case final p?) (s, p)];
    if (!master) {
      for (final (s, p) in all) {
        if ((p.getAttribute('idx') ?? '0') == idx && (idx != '0' || _kindOf(p.getAttribute('type')) == _kindOf(type))) return s;
      }
    }
    for (final (s, p) in all) {
      if ((p.getAttribute('type') ?? 'obj') == type) return s;
    }
    for (final (s, p) in all) {
      if (_kindOf(p.getAttribute('type')) == _kindOf(type)) return s;
    }
    return null;
  }

  static String _kindOf(String? t) => switch (t) { 'title' || 'ctrTitle' => 'title', 'dt' || 'ftr' || 'sldNum' || 'hdr' => t!, 'pic' => 'pic', _ => 'body' };

  PShape? _shape(XmlElement e, XmlElement? lay, XmlElement? mas, {required bool fixed}) {
    final nv = e.childElements.firstOrNull, c = nv == null ? null : child(nv, 'cNvPr');
    if (c == null || c.getAttribute('hidden') == '1') return null;
    final id = int.tryParse(c.getAttribute('id') ?? '') ?? 0, name = c.getAttribute('name') ?? '';
    final ph = elems(nv!, 'ph').firstOrNull;
    // خانات القالب والتخطيط لا تُرسم بنفسها
    if (fixed && ph != null) return null;
    switch (e.localName) {
      case 'sp' || 'cxnSp' || 'pic':
        final sp = child(e, 'spPr'), a = _match(lay, ph), b = _match(mas, a == null ? ph : elems(a, 'ph').firstOrNull ?? ph, master: true);
        XmlElement? pr(XmlElement? x) => x == null ? null : child(x, 'spPr');
        final box = _box(child(sp ?? e, 'xfrm')) ?? _box(pr(a) == null ? null : child(pr(a)!, 'xfrm')) ?? _box(pr(b) == null ? null : child(pr(b)!, 'xfrm'));
        if (box == null) return null;
        final style = child(e, 'style'), geoEl = [sp, pr(a), pr(b)].map((x) => x == null ? null : child(x, 'prstGeom') ?? child(x, 'custGeom')).whereType<XmlElement>().firstOrNull;
        final ln = [sp, pr(a), pr(b)].map((x) => x == null ? null : child(x, 'ln')).whereType<XmlElement>().firstOrNull;
        var fill = _fill(sp) ?? _fill(pr(a)) ?? _fill(pr(b)) ?? _styleFill(style == null ? null : child(style, 'fillRef'));
        if (fill?.color?.alpha == 0) fill = null;
        final geom = geoEl?.localName == 'prstGeom' ? geoEl!.getAttribute('prst') ?? 'rect' : (geoEl == null ? 'rect' : 'custom');
        final line = _line(ln, style == null ? null : child(style, 'lnRef'));
        final isLine = e.localName == 'cxnSp' || geom == 'line';
        final phType = ph == null ? null : ph.getAttribute('type') ?? 'body';
        Uint8List? image;
        var crop = (0.0, 0.0, 0.0, 0.0);
        if (e.localName == 'pic') {
          final bf = child(e, 'blipFill');
          image = bf == null ? null : _blip(bf);
          final r = bf == null ? null : child(bf, 'srcRect');
          crop = (_n(r, 'l') / 100000, _n(r, 't') / 100000, _n(r, 'r') / 100000, _n(r, 'b') / 100000);
        }
        final body = child(e, 'txBody');
        return PShape(
          kind: e.localName == 'pic' ? PKind.picture : (isLine ? PKind.line : PKind.shape),
          el: e,
          id: id,
          name: name,
          box: box,
          geom: geom,
          adj: {for (final g in geoEl == null ? const <XmlElement>[] : elems(geoEl, 'gd')) if (RegExp(r'^val (-?\d+)$').firstMatch(g.getAttribute('fmla') ?? '') case final m?) g.getAttribute('name') ?? '': double.parse(m[1]!)},
          path: geom == 'custom' ? _custom(geoEl!) : const [],
          fill: fill,
          line: line,
          image: image,
          crop: crop,
          ph: phType,
          phIdx: ph?.getAttribute('idx'),
          fixed: fixed,
          shadow: elems(sp ?? e, 'outerShdw').isNotEmpty,
          text: body == null ? null : _text(body, ph: ph, lay: a, mas: b, master: mas, style: style),
          label: c.getAttribute('descr') ?? '',
        );
      case 'graphicFrame':
        final box = _box(child(e, 'xfrm'));
        if (box == null) return null;
        final tbl = elems(e, 'tbl').firstOrNull;
        if (tbl != null) return PShape(kind: PKind.table, el: e, id: id, name: name, box: box, table: _table(tbl, box), fixed: fixed);
        final ch = elems(e, 'chart').firstOrNull, cid = ch?.attributes.where((a) => a.name.local == 'id').firstOrNull?.value, cp = pkg.target(_part, cid);
        final root = cp == null || !pkg.has(cp) ? null : pkg.xml(cp)?.rootElement;
        final m = root == null ? null : chartOf(root, theme: themeColors, framed: false);
        // SmartArt وكائنات أخرى: الصورة المحفوظة لها إن وجدت
        final alt = _blip(e);
        return PShape(kind: m != null ? PKind.chart : (alt != null ? PKind.picture : PKind.other), el: e, id: id, name: name, box: box, chart: m, image: alt, fixed: fixed);
      case 'grpSp':
        final x = child(child(e, 'grpSpPr') ?? e, 'xfrm'), box = _box(x);
        if (box == null || x == null) return null;
        final co = child(x, 'chOff'), ce = child(x, 'chExt');
        final ox = _n(co, 'x') / emu, oy = _n(co, 'y') / emu, sx = _n(ce, 'cx') == 0 ? 1.0 : box.w / (_n(ce, 'cx') / emu), sy = _n(ce, 'cy') == 0 ? 1.0 : box.h / (_n(ce, 'cy') / emu);
        final kids = [for (final k in e.childElements) if (_shape(k, lay, mas, fixed: fixed) case final s?) _moved(s, (b) => PBox(box.x + (b.x - ox) * sx, box.y + (b.y - oy) * sy, b.w * sx, b.h * sy, rot: b.rot, flipH: b.flipH, flipV: b.flipV))];
        return PShape(kind: PKind.group, el: e, id: id, name: name, box: box, children: kids, fixed: fixed);
      case 'AlternateContent':
        final f = child(e, 'Fallback') ?? child(e, 'Choice');
        return f?.childElements.firstOrNull == null ? null : _shape(f!.childElements.first, lay, mas, fixed: fixed);
    }
    return null;
  }

  static PShape _moved(PShape s, PBox Function(PBox b) f) => PShape(
        kind: s.kind, el: s.el, id: s.id, name: s.name, box: f(s.box), geom: s.geom, adj: s.adj, path: s.path, fill: s.fill, line: s.line, text: s.text, image: s.image, crop: s.crop, table: s.table, chart: s.chart, //
        children: [for (final c in s.children) _moved(c, f)], ph: s.ph, phIdx: s.phIdx, fixed: s.fixed, shadow: s.shadow, label: s.label,
      );

  static List<(String, List<double>)> _custom(XmlElement geo) {
    final out = <(String, List<double>)>[];
    for (final p in elems(geo, 'path')) {
      final w = math.max(1.0, _n(p, 'w', 1)), h = math.max(1.0, _n(p, 'h', 1));
      List<double> pts(XmlElement c) => [for (final x in elems(c, 'pt')) ...[_n(x, 'x') / w, _n(x, 'y') / h]];
      for (final c in p.childElements) {
        switch (c.localName) {
          case 'moveTo':
            out.add(('m', pts(c)));
          case 'lnTo':
            out.add(('l', pts(c)));
          case 'cubicBezTo':
            out.add(('c', pts(c)));
          case 'quadBezTo':
            final q = pts(c);
            if (q.length == 4) out.add(('q', q));
          case 'close':
            out.add(('z', const []));
        }
      }
    }
    return [for (final x in out) if (x.$1 == 'z' || (x.$2.isNotEmpty && x.$2.every((v) => v.isFinite))) x];
  }

  // ───────── النص ─────────

  PText _text(XmlElement body, {XmlElement? ph, XmlElement? lay, XmlElement? mas, XmlElement? master, XmlElement? style, PColor? tableColor, bool tableBold = false}) {
    final kind = ph == null ? null : _kindOf(ph.getAttribute('type'));
    final tx = master == null ? null : child(master, 'txStyles');
    final base = tx == null ? null : child(tx, switch (kind) { 'title' => 'titleStyle', 'body' || 'pic' => 'bodyStyle', _ => 'otherStyle' });
    XmlElement? lst(XmlElement? s) => s == null || child(s, 'txBody') == null ? null : child(child(s, 'txBody')!, 'lstStyle');
    XmlElement? at(XmlElement? l, int n) => l == null ? null : child(l, 'lvl${n + 1}pPr') ?? child(l, 'defPPr');
    final def = child(pkg.pres, 'defaultTextStyle');
    final src = <_Src>[(n) => ph == null ? at(def, n) : null, (n) => at(base, n), (n) => at(lst(mas), n), (n) => at(lst(lay), n), (n) => at(child(body, 'lstStyle'), n)];
    final bps = [mas, lay].map((s) => s == null || child(s, 'txBody') == null ? null : child(child(s, 'txBody')!, 'bodyPr')).whereType<XmlElement>().toList()..add(child(body, 'bodyPr') ?? pEl('<a:bodyPr/>'));
    String? b(String a) => [for (final e in bps.reversed) e.getAttribute(a)].whereType<String>().firstOrNull;
    double ins(String a, double d) => b(a) == null ? d : (double.tryParse(b(a)!) ?? d * emu) / emu;
    var fit = 'none', scale = 1.0, cut = 0.0;
    for (final e in bps) {
      if (child(e, 'noAutofit') != null) fit = 'none';
      if (child(e, 'spAutoFit') != null) fit = 'shape';
      if (child(e, 'normAutofit') case final n?) {
        fit = 'norm';
        scale = _n(n, 'fontScale', 100000) / 100000;
        cut = _n(n, 'lnSpcReduction') / 100000;
      }
    }
    final fr = style == null ? null : child(style, 'fontRef'), fontColor = fr == null ? null : _color(fr);
    final counters = List.filled(9, 0);
    final paras = <PPara>[];
    String? lastAuto;
    for (final p in body.childElements.where((e) => e.localName == 'p')) {
      final pPr = child(p, 'pPr'), lvl = (int.tryParse(pPr?.getAttribute('lvl') ?? '') ?? 0).clamp(0, 8);
      final chain = [for (final s in src) if (s(lvl) case final e?) e, if (pPr != null) pPr];
      String? a(String n) => [for (final e in chain.reversed) e.getAttribute(n)].whereType<String>().firstOrNull;
      XmlElement? k(String n) => [for (final e in chain.reversed) child(e, n)].whereType<XmlElement>().firstOrNull;
      final runs = <PRun>[], rBase = [for (final e in chain) if (child(e, 'defRPr') case final d?) d];
      for (final r in p.childElements) {
        final rPr = child(r, 'rPr');
        switch (r.localName) {
          case 'r':
            runs.add(_run(child(r, 't')?.innerText ?? '', [...rBase, if (rPr != null) rPr], scale, fontColor, tableColor, tableBold));
          case 'br':
            runs.add(_run('\n', [...rBase, if (rPr != null) rPr], scale, fontColor, tableColor, tableBold));
          case 'fld':
            final type = r.getAttribute('type') ?? '';
            runs.add(_run(type == 'slidenum' ? '$_number' : child(r, 't')?.innerText ?? '', [...rBase, if (rPr != null) rPr], scale, fontColor, tableColor, tableBold, field: type));
        }
      }
      final end = child(p, 'endParaRPr'), endRun = _run('', [...rBase, if (end != null) end], scale, fontColor, tableColor, tableBold);
      final size = runs.isEmpty ? endRun.size : runs.first.size;
      double space(String n) {
        final s = k(n);
        if (s == null) return 0;
        final pct = child(s, 'spcPct'), pts = child(s, 'spcPts');
        return pts != null ? _n(pts, 'val') / 100 * scale : (pct == null ? 0 : _n(pct, 'val') / 100000 * size * 1.2);
      }

      final ls = k('lnSpc'), lp = ls == null ? null : child(ls, 'spcPct'), lx = ls == null ? null : child(ls, 'spcPts');
      // العلامة: آخر ما ذُكر من buNone / buChar / buAutoNum
      XmlElement? bu;
      for (final e in chain) {
        bu = e.childElements.where((x) => const {'buNone', 'buChar', 'buAutoNum', 'buBlip'}.contains(x.localName)).firstOrNull ?? bu;
      }
      String? mark;
      final empty = runs.every((r) => r.text.trim().isEmpty);
      if (bu != null && !empty) {
        if (bu.localName == 'buChar') mark = bulletText(bu.getAttribute('char') ?? '•');
        if (bu.localName == 'buBlip') mark = '•';
        if (bu.localName == 'buAutoNum') {
          final type = bu.getAttribute('type') ?? 'arabicPeriod', start = _n(bu, 'startAt', 1).round();
          if (lastAuto != '$type$lvl' && counters[lvl] == 0) counters[lvl] = start - 1;
          counters[lvl]++;
          for (var i = lvl + 1; i < 9; i++) {
            counters[i] = 0;
          }
          mark = _auto(counters[lvl], type);
          lastAuto = '$type$lvl';
        }
      }
      if (bu?.localName != 'buAutoNum' && !empty) {
        for (var i = lvl; i < 9; i++) {
          counters[i] = 0;
        }
      }
      final bs = k('buSzPct'), rtl = a('rtl') == '1' || a('rtl') == 'true';
      paras.add(PPara(
        runs,
        align: a('algn') ?? 'l',
        rtl: rtl,
        level: lvl,
        marL: (double.tryParse(a('marL') ?? '') ?? 0) / emu,
        indent: (double.tryParse(a('indent') ?? '') ?? 0) / emu,
        before: space('spcBef'),
        after: space('spcAft'),
        line: lp == null ? 1 - cut : math.max(0.5, _n(lp, 'val', 100000) / 100000 - cut),
        exact: lx == null ? null : _n(lx, 'val') / 100,
        bullet: mark,
        bulletColor: _color(k('buClr')),
        bulletFont: k('buFont')?.getAttribute('typeface'),
        bulletSize: bs == null ? 1 : _n(bs, 'val', 100000) / 100000,
        endSize: endRun.size,
      ));
    }
    return PText(paras, anchor: b('anchor') ?? 't', left: ins('lIns', 7.2), right: ins('rIns', 7.2), top: ins('tIns', 3.6), bottom: ins('bIns', 3.6), wrap: b('wrap') != 'none', vert: b('vert') ?? 'horz', fit: fit, scale: scale, columns: int.tryParse(b('numCol') ?? '') ?? 1, center: b('anchorCtr') == '1');
  }

  static String _auto(int n, String type) {
    final (fmt, wrap) = (type.replaceAll(RegExp(r'(Period|ParenR|ParenBoth|Plain|Minus)$'), ''), RegExp(r'(Period|ParenR|ParenBoth|Plain|Minus)$').firstMatch(type)?[0] ?? 'Period');
    final t = numberText(n, switch (fmt) { 'alphaLc' => 'lowerLetter', 'alphaUc' => 'upperLetter', 'romanLc' => 'lowerRoman', 'romanUc' => 'upperRoman', 'arabic1' || 'arabic2' => fmt == 'arabic1' ? 'arabicAlpha' : 'arabicAbjad', _ => 'decimal' });
    return switch (wrap) { 'ParenR' => '$t)', 'ParenBoth' => '($t)', 'Plain' => t, 'Minus' => '$t-', _ => '$t.' };
  }

  PRun _run(String text, List<XmlElement> chain, double scale, PColor? style, PColor? table, bool tableBold, {String? field}) {
    String? a(String n) => [for (final e in chain.reversed) e.getAttribute(n)].whereType<String>().firstOrNull;
    XmlElement? k(String n) => [for (final e in chain.reversed) child(e, n)].whereType<XmlElement>().firstOrNull;
    // لون الجدول أو نمط الشكل يغلب القالب، ولون التشغيل نفسه يغلبهما
    final own = chain.isNotEmpty && chain.last.localName == 'rPr' ? _fill(chain.last) : null, inherited = _fill([for (final e in chain.reversed) if (child(e, 'solidFill') != null || child(e, 'gradFill') != null) e].firstOrNull);
    final f = own ?? (table != null ? PFill.solid(table) : (style != null ? PFill.solid(style) : inherited));
    final hl = k('hlinkClick'), rid = hl?.attributes.where((x) => x.name.local == 'id').firstOrNull?.value;
    final link = rid == null || rid.isEmpty ? null : pkg.relMap(_part)[rid]?.$2;
    String? font(String n) {
      final t = k(n)?.getAttribute('typeface');
      if (t == null || t.isEmpty) return null;
      if (!t.startsWith('+')) return t;
      final v = _font[t] ?? '';
      return v.isEmpty ? null : v;
    }

    return PRun(
      text,
      bold: a('b') == null ? tableBold : a('b') == '1' || a('b') == 'true',
      italic: a('i') == '1' || a('i') == 'true',
      underline: (a('u') ?? 'none') != 'none' || (link != null && own == null),
      strike: (a('strike') ?? 'noStrike') != 'noStrike',
      size: (double.tryParse(a('sz') ?? '') ?? 1800) / 100 * scale,
      baseline: (double.tryParse(a('baseline') ?? '') ?? 0) / 100000,
      spacing: (double.tryParse(a('spc') ?? '') ?? 0) / 100,
      color: link != null && own == null ? PColor(_theme['hlink'] ?? '0563C1') : f?.color ?? f?.stops.firstOrNull?.$2 ?? PColor(_theme[_map['tx1'] ?? 'dk1'] ?? '000000'),
      font: font('latin'),
      fontCs: font('cs') ?? font('latin'),
      highlight: _color(k('highlight'))?.hex,
      link: link,
      field: field,
    );
  }

  // ───────── الجداول ─────────

  PTable _table(XmlElement t, PBox box) {
    final pr = child(t, 'tblPr'), cols = [for (final g in child(t, 'tblGrid')?.childElements ?? const <XmlElement>[]) if (g.localName == 'gridCol') _n(g, 'w') / emu];
    final rows = t.childElements.where((e) => e.localName == 'tr').toList();
    bool on(String n) => pr?.getAttribute(n) == '1';
    final sid = pr == null ? '' : child(pr, 'tableStyleId')?.innerText ?? '', style = _tableStyle(sid);
    final n = rows.length, m = cols.length;
    final out = <List<PCell>>[];
    for (final (r, tr) in rows.indexed) {
      final list = <PCell>[];
      for (final (c, tc) in tr.childElements.where((e) => e.localName == 'tc').indexed) {
        final p = child(tc, 'tcPr'), head = on('firstRow') && r == 0, foot = on('lastRow') && r == n - 1, side = (on('firstCol') && c == 0) || (on('lastCol') && c == m - 1);
        final band = on('bandRow') && ((r - (on('firstRow') ? 1 : 0)).isEven) || (on('bandCol') && (c - (on('firstCol') ? 1 : 0)).isEven);
        final look = style(head: head, foot: foot, side: side, band: band);
        final own = _fill(p);
        PLine? edge(String k, PLine? d) {
          final l = p == null ? null : child(p, k);
          return l == null ? d : _line(l);
        }

        final covered = tc.getAttribute('hMerge') == '1' || tc.getAttribute('vMerge') == '1';
        final body = child(tc, 'txBody') ?? pEl('<a:txBody><a:bodyPr/><a:p/></a:txBody>');
        final tx = _text(body, tableColor: look.text, tableBold: look.bold);
        list.add(PCell(
          PText(tx.paras, anchor: p?.getAttribute('anchor') ?? 't', left: _n(p, 'marL', 91440) / emu, right: _n(p, 'marR', 91440) / emu, top: _n(p, 'marT', 45720) / emu, bottom: _n(p, 'marB', 45720) / emu, vert: p?.getAttribute('vert') ?? 'horz'),
          fill: identical(own, _none) ? null : own ?? look.fill,
          span: math.max(1, _n(tc, 'gridSpan', 1).round()),
          rows: math.max(1, _n(tc, 'rowSpan', 1).round()),
          covered: covered,
          left: edge('lnL', look.line),
          right: edge('lnR', look.line),
          top: edge('lnT', look.line),
          bottom: edge('lnB', look.line),
          el: tc,
        ));
      }
      out.add(list);
    }
    return PTable(cols.isEmpty ? [box.w] : cols, [for (final r in rows) _n(r, 'h') / emu], out, rtl: on('rtl'));
  }

  ({PFill? fill, PColor text, bool bold, PLine? line}) Function({required bool head, required bool foot, required bool side, required bool band}) _tableStyle(String id) {
    final dark = PColor(_theme[_map['tx1'] ?? 'dk1'] ?? '000000'), light = PColor(_theme[_map['bg1'] ?? 'lt1'] ?? 'FFFFFF');
    // النمط من الملف نفسه إن كُتب فيه
    final def = pkg.has('ppt/tableStyles.xml') ? elems(pkg.xml('ppt/tableStyles.xml')!, 'tblStyle').where((e) => e.getAttribute('styleId') == id).firstOrNull : null;
    if (def != null) {
      return ({required head, required foot, required side, required band}) {
        PFill? fill;
        PColor? text;
        var bold = false;
        PLine? line;
        void take(String n) {
          final e = child(def, n);
          if (e == null) return;
          final ts = child(e, 'tcTxStyle'), cs = child(e, 'tcStyle');
          if (ts != null) {
            text = _color(ts) ?? text;
            if (ts.getAttribute('b') == 'on') bold = true;
          }
          if (cs != null) {
            final f = child(cs, 'fill');
            fill = f == null ? fill : _fill(f) ?? fill;
            final l = elems(cs, 'ln').firstOrNull;
            if (l != null) line = _line(l) ?? line;
          }
        }

        take('wholeTbl');
        if (band) take('band1H');
        if (side) take('firstCol');
        if (foot) take('lastRow');
        if (head) take('firstRow');
        return (fill: fill?.color?.alpha == 0 ? null : fill, text: text ?? dark, bold: bold, line: line);
      };
    }
    const accents = {'{5C22544A-7EE6-4342-B048-85BDC9FD1C3A}': 'accent1', '{21E4AEA4-8DFA-4A89-87EB-49C32662AFE0}': 'accent2', '{F5AB1C69-6EDB-4FF4-983F-18BD219EF322}': 'accent3', '{00A15C55-8517-42AA-B614-E9B94910E393}': 'accent4', '{7DF18680-E054-41AD-8BC1-D1AEF772440D}': 'accent5', '{93296810-A885-4BE3-A3E7-6D5BEEA58F35}': 'accent6'};
    final a = accents[id];
    if (a != null) {
      final c = _theme[a] ?? '4472C4';
      String tint(double x) {
        final v = int.parse(c, radix: 16);
        return [16, 8, 0].map((s) => (255 - (255 - ((v >> s) & 255)) * x).round().toRadixString(16).padLeft(2, '0')).join().toUpperCase();
      }

      return ({required head, required foot, required side, required band}) => head || foot || side
          ? (fill: PFill.solid(PColor(c)), text: light, bold: true, line: PLine(light, 1))
          : (fill: PFill.solid(PColor(tint(band ? 0.4 : 0.2))), text: dark, bold: false, line: PLine(light, 1));
    }
    // {5940675A…} شبكة بلا نمط، والبقية المجهولة
    final grid = id == '{5940675A-B579-460E-94D1-54222C63F5DA}' ? PLine(dark, 1) : null;
    return ({required head, required foot, required side, required band}) => (fill: null, text: dark, bold: false, line: grid);
  }
}
