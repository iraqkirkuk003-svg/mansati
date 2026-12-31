import 'dart:math' as math;

import '../draw/chart_draw.dart';
import 'slide_model.dart';

/// أمر رسم في مسار: M نقطة بداية، L خط، C منحنى، Z إغلاق. الإحداثيات بالنقاط من أعلى يسار الشكل.
typedef GeoCmd = (String, List<double>);

/// مسار شكل جاهز أو حر بمقاس [w]×[h].
List<GeoCmd> shapePath(PShape s, double w, double h) {
  double adj(String n, double d) => (s.adj[n] ?? d) / 100000;
  List<GeoCmd> poly(List<(double, double)> p) => [('M', [p.first.$1, p.first.$2]), for (final x in p.skip(1)) ('L', [x.$1, x.$2]), ('Z', const [])];
  List<GeoCmd> round(double x, double y, double w, double h, double tl, double tr, double br, double bl) {
    const k = 0.5523;
    GeoCmd arc(double x1, double y1, double x2, double y2, double x3, double y3) => ('C', [x1, y1, x2, y2, x3, y3]);
    return [
      ('M', [x + tl, y]), ('L', [x + w - tr, y]), if (tr > 0) arc(x + w - tr * (1 - k), y, x + w, y + tr * (1 - k), x + w, y + tr), //
      ('L', [x + w, y + h - br]), if (br > 0) arc(x + w, y + h - br * (1 - k), x + w - br * (1 - k), y + h, x + w - br, y + h),
      ('L', [x + bl, y + h]), if (bl > 0) arc(x + bl * (1 - k), y + h, x, y + h - bl * (1 - k), x, y + h - bl),
      ('L', [x, y + tl]), if (tl > 0) arc(x, y + tl * (1 - k), x + tl * (1 - k), y, x + tl, y), ('Z', const []),
    ];
  }

  List<GeoCmd> oval(double x, double y, double w, double h) {
    const k = 0.5523;
    final rx = w / 2, ry = h / 2, cx = x + rx, cy = y + ry;
    return [
      ('M', [cx, y]), ('C', [cx + rx * k, y, x + w, cy - ry * k, x + w, cy]), ('C', [x + w, cy + ry * k, cx + rx * k, y + h, cx, y + h]), //
      ('C', [cx - rx * k, y + h, x, cy + ry * k, x, cy]), ('C', [x, cy - ry * k, cx - rx * k, y, cx, y]), ('Z', const []),
    ];
  }

  /// قوس بيضوي كنقاط: من زاوية [a] بمقدار [d] (درجات، 0 يمين، باتجاه عقرب الساعة).
  List<(double, double)> arc(double cx, double cy, double rx, double ry, double a, double d) => [
        for (var i = 0, n = math.max(6, (d.abs() / 6).ceil()); i <= n; i++) (cx + rx * math.cos((a + d * i / n) * math.pi / 180), cy + ry * math.sin((a + d * i / n) * math.pi / 180)),
      ];

  if (s.geom == 'custom' && s.path.isNotEmpty) {
    return [
      for (final (c, p) in s.path)
        switch (c) {
          'm' => ('M', [p[0] * w, p[1] * h]),
          'l' => ('L', [p[0] * w, p[1] * h]),
          'c' when p.length >= 6 => ('C', [for (var i = 0; i < 6; i++) p[i] * (i.isEven ? w : h)]),
          'q' => ('L', [p[2] * w, p[3] * h]),
          'z' => ('Z', const <double>[]),
          _ => ('L', [p[p.length - 2] * w, p[p.length - 1] * h]),
        },
    ];
  }
  final m = math.min(w, h);
  switch (s.geom) {
    case 'ellipse' || 'flowChartConnector':
      return oval(0, 0, w, h);
    case 'roundRect' || 'flowChartAlternateProcess':
      final r = m * adj('adj', 16667).clamp(0, 0.5);
      return round(0, 0, w, h, r, r, r, r);
    case 'flowChartTerminator':
      return round(0, 0, w, h, m / 2, m / 2, m / 2, m / 2);
    case 'round1Rect':
      final r = m * adj('adj', 16667);
      return round(0, 0, w, h, 0, r, 0, 0);
    case 'round2SameRect':
      final a = m * adj('adj1', 16667), b = m * adj('adj2', 0);
      return round(0, 0, w, h, a, a, b, b);
    case 'round2DiagRect':
      final a = m * adj('adj1', 16667), b = m * adj('adj2', 0);
      return round(0, 0, w, h, a, b, a, b);
    case 'snip1Rect':
      final r = m * adj('adj', 16667);
      return poly([(0, 0), (w - r, 0), (w, r), (w, h), (0, h)]);
    case 'snip2DiagRect' || 'snip2SameRect':
      final r = m * adj('adj2', 16667);
      return poly([(0, 0), (w - r, 0), (w, r), (w, h), (r, h), (0, h - r)]);
    case 'triangle':
      return poly([(w * adj('adj', 50000), 0), (w, h), (0, h)]);
    case 'parallelogram':
      final d = math.min(w, m * adj('adj', 25000));
      return poly([(d, 0), (w, 0), (w - d, h), (0, h)]);
    case 'trapezoid':
      final d = math.min(w / 2, m * adj('adj', 25000));
      return poly([(d, 0), (w - d, 0), (w, h), (0, h)]);
    case 'hexagon':
      final d = math.min(w / 2, m * adj('adj', 25000));
      return poly([(d, 0), (w - d, 0), (w, h / 2), (w - d, h), (d, h), (0, h / 2)]);
    case 'homePlate':
      final d = math.min(w, m * adj('adj', 50000));
      return poly([(0, 0), (w - d, 0), (w, h / 2), (w - d, h), (0, h)]);
    case 'chevron':
      final d = math.min(w, m * adj('adj', 50000));
      return poly([(0, 0), (w - d, 0), (w, h / 2), (w - d, h), (0, h), (d, h / 2)]);
    case 'rightArrow' || 'leftArrow' || 'notchedRightArrow' || 'stripedRightArrow':
      final t = h * adj('adj1', 50000) / 2, d = math.min(w, m * adj('adj2', 50000));
      final p = [(0.0, h / 2 - t), (w - d, h / 2 - t), (w - d, 0.0), (w, h / 2), (w - d, h), (w - d, h / 2 + t), (0.0, h / 2 + t)];
      return poly(s.geom == 'leftArrow' ? [for (final (x, y) in p) (w - x, y)] : p);
    case 'upArrow' || 'downArrow':
      final t = w * adj('adj1', 50000) / 2, d = math.min(h, m * adj('adj2', 50000));
      final p = [(w / 2 - t, h), (w / 2 - t, d), (0.0, d), (w / 2, 0.0), (w, d), (w / 2 + t, d), (w / 2 + t, h)];
      return poly(s.geom == 'downArrow' ? [for (final (x, y) in p) (x, h - y)] : p);
    case 'leftRightArrow':
      final t = h * adj('adj1', 50000) / 2, d = math.min(w / 2, m * adj('adj2', 50000));
      return poly([(0, h / 2), (d, 0), (d, h / 2 - t), (w - d, h / 2 - t), (w - d, 0), (w, h / 2), (w - d, h), (w - d, h / 2 + t), (d, h / 2 + t), (d, h)]);
    case 'plus' || 'mathPlus':
      final d = m * (s.geom == 'plus' ? adj('adj', 25000) : 0.38);
      return poly([(d, 0), (w - d, 0), (w - d, d), (w, d), (w, h - d), (w - d, h - d), (w - d, h), (d, h), (d, h - d), (0, h - d), (0, d), (d, d)]);
    case 'star4' || 'star6' || 'star7' || 'star8' || 'star10' || 'star12' || 'star16' || 'star24' || 'star32':
      final n = int.parse(s.geom.substring(4)), k = (s.adj['adj'] ?? (n == 4 ? 12500 : 37500)) / 50000;
      return poly([for (var i = 0; i < n * 2; i++) (w / 2 + math.sin(i * math.pi / n) * w / 2 * (i.isEven ? 1 : k), h / 2 - math.cos(i * math.pi / n) * h / 2 * (i.isEven ? 1 : k))]);
    case 'pie' || 'chord' || 'arc':
      final a = (s.adj['adj1'] ?? (s.geom == 'arc' ? 16200000 : 0)) / 60000, b = (s.adj['adj2'] ?? (s.geom == 'arc' ? 0 : 16200000)) / 60000;
      final p = arc(w / 2, h / 2, w / 2, h / 2, a, (b - a) % 360);
      final c = poly([...p, if (s.geom == 'pie') (w / 2, h / 2)]);
      return s.geom == 'arc' ? c.sublist(0, c.length - 1) : c;
    case 'donut':
      final t = m * adj('adj', 25000);
      return [...oval(0, 0, w, h), ...oval(t, t, w - 2 * t, h - 2 * t)];
    case 'frame':
      final t = m * adj('adj1', 12500);
      return [...poly([(0, 0), (w, 0), (w, h), (0, h)]), ...poly([(t, t), (t, h - t), (w - t, h - t), (w - t, t)])];
    case 'can' || 'flowChartMagneticDisk':
      final r = math.min(h / 2, m * adj('adj', 25000)) / 2;
      return poly([...arc(w / 2, r, w / 2, r, 180, 180), ...arc(w / 2, h - r, w / 2, r, 0, 180)]);
    case 'heart':
      return [('M', [w / 2, h * 0.25]), ('C', [w * 0.6, -h * 0.08, w * 1.08, h * 0.08, w * 0.95, h * 0.45]), ('C', [w * 0.87, h * 0.66, w * 0.62, h * 0.85, w / 2, h]), ('C', [w * 0.38, h * 0.85, w * 0.13, h * 0.66, w * 0.05, h * 0.45]), ('C', [-w * 0.08, h * 0.08, w * 0.4, -h * 0.08, w / 2, h * 0.25]), ('Z', const [])];
    case 'cloud' || 'cloudCallout':
      const p = [(0.18, 0.35, 0.17), (0.38, 0.22, 0.2), (0.62, 0.2, 0.19), (0.82, 0.36, 0.17), (0.84, 0.62, 0.16), (0.64, 0.78, 0.19), (0.38, 0.78, 0.2), (0.17, 0.62, 0.16)];
      final out = <(double, double)>[];
      for (var a = 0; a < 360; a += 4) {
        // الحد الخارجي لمجموع الدوائر من المركز
        var best = 0.0;
        final cx = math.cos(a * math.pi / 180), cy = math.sin(a * math.pi / 180);
        for (final (x, y, r) in p) {
          final dx = x - 0.5, dy = y - 0.5, t = dx * cx + dy * cy, q = r * r - (dx * dx + dy * dy - t * t);
          if (q > 0) best = math.max(best, t + math.sqrt(q));
        }
        out.add((w / 2 + cx * best * w, h / 2 + cy * best * h));
      }
      return poly(out);
    case 'wedgeRectCallout' || 'wedgeRoundRectCallout' || 'wedgeEllipseCallout':
      final x = w / 2 + w * adj('adj1', -20833), y = h / 2 + h * adj('adj2', 62500);
      if (s.geom == 'wedgeEllipseCallout') {
        final a = math.atan2((y - h / 2) / h, (x - w / 2) / w) * 180 / math.pi;
        return poly([...arc(w / 2, h / 2, w / 2, h / 2, a + 12, 336), (x, y)]);
      }
      final below = (y - h / 2).abs() / h >= (x - w / 2).abs() / w, right = x > w / 2, down = y > h / 2;
      final a = right ? 0.58 : 0.17, b = right ? 0.83 : 0.42;
      if (below) return poly([(0, 0), if (!down) ...[(w * a, 0), (x, y), (w * b, 0)], (w, 0), (w, h), if (down) ...[(w * b, h), (x, y), (w * a, h)], (0, h)]);
      final c = down ? 0.58 : 0.17, d = down ? 0.83 : 0.42;
      return poly([(0, 0), (w, 0), if (right) ...[(w, h * c), (x, y), (w, h * d)], (w, h), (0, h), if (!right) ...[(0, h * d), (x, y), (0, h * c)]]);
    case 'line' || 'straightConnector1':
      return [('M', [0, 0]), ('L', [w, h])];
    case 'bentConnector2':
      return [('M', [0, 0]), ('L', [w, 0]), ('L', [w, h])];
    case 'bentConnector3' || 'bentConnector4' || 'bentConnector5':
      final x = w * adj('adj1', 50000);
      return [('M', [0, 0]), ('L', [x, 0]), ('L', [x, h]), ('L', [w, h])];
    case 'curvedConnector2' || 'curvedConnector3' || 'curvedConnector4' || 'curvedConnector5':
      final x = w * adj('adj1', 50000);
      return [('M', [0, 0]), ('C', [x, 0, x, h, w, h])];
    case 'leftBrace' || 'rightBrace' || 'leftBracket' || 'rightBracket':
      final left = s.geom.startsWith('left'), brace = s.geom.endsWith('Brace');
      double x(double v) => left ? v * w : w - v * w;
      return brace
          ? [('M', [x(1), 0]), ('C', [x(0.3), 0, x(0.7), h / 2, x(0), h / 2]), ('C', [x(0.7), h / 2, x(0.3), h, x(1), h])]
          : [('M', [x(1), 0]), ('C', [x(0), 0, x(0), 0, x(0), h * 0.1]), ('L', [x(0), h * 0.9]), ('C', [x(0), h, x(0), h, x(1), h])];
    default:
      final p = shapePoints(s.geom);
      return p == null ? poly([(0, 0), (w, 0), (w, h), (0, h)]) : poly([for (final (x, y) in p) (x * w, y * h)]);
  }
}

/// أشكال مفتوحة: حد بلا تعبئة.
bool openGeom(String g) => g == 'line' || g == 'arc' || g.contains('onnector') || g.endsWith('Brace') || g.endsWith('Bracket');

/// ما تحتاجه الشريحة من لوحة الرسم. تنفّذه الشاشة وملف PDF، فتظهر الشريحة نفسها في الاثنين.
abstract class SlideSink {
  void save();
  void restore();
  void translate(double x, double y);

  /// دوران بالدرجات باتجاه عقرب الساعة، وقلب.
  void rotate(double degrees);
  void flip(bool h, bool v);
  void clip(List<GeoCmd> path);
  void fill(List<GeoCmd> path, PFill f, double w, double h);
  void stroke(List<GeoCmd> path, PLine l);

  /// صورة في المستطيل مع قصّها.
  void image(List<int> bytes, double x, double y, double w, double h, (double, double, double, double) crop);

  /// نص داخل إطار [w]×[h] من نقطة الأصل. يرجع ارتفاعه.
  void text(PText t, double w, double h);
  double textHeight(PText t, double w);
  DrawPad get pad;
}

void drawSlide(SlideSink c, PSlide s, double w, double h, {bool Function(PShape s)? skip, (double, double)? Function(PShape s)? shift, bool placeholders = false}) {
  final all = <GeoCmd>[('M', [0, 0]), ('L', [w, 0]), ('L', [w, h]), ('L', [0, h]), ('Z', const [])];
  c.fill(all, s.background, w, h);
  for (final x in s.shapes) {
    if (skip?.call(x) ?? false) continue;
    final d = shift?.call(x);
    if (d != null) {
      c.save();
      c.translate(d.$1, d.$2);
    }
    drawShape(c, x, placeholders: placeholders);
    if (d != null) c.restore();
  }
}

void drawShape(SlideSink c, PShape s, {bool placeholders = false, bool text = true}) {
  final b = s.box;
  if (b.w < 0 || b.h < 0) return;
  c.save();
  c.translate(b.cx, b.cy);
  if (b.rot != 0) c.rotate(b.rot);
  final flipped = b.flipH || b.flipV;
  c.save();
  if (flipped) c.flip(b.flipH, b.flipV);
  c.translate(-b.w / 2, -b.h / 2);
  switch (s.kind) {
    case PKind.group:
      c.restore();
      c.restore();
      if (b.rot != 0) {
        c.save();
        c.translate(b.cx, b.cy);
        c.rotate(b.rot);
        c.translate(-b.cx, -b.cy);
      }
      for (final k in s.children) {
        drawShape(c, k, placeholders: placeholders, text: text);
      }
      if (b.rot != 0) c.restore();
      return;
    case PKind.table:
      _table(c, s.table!, b, text);
    case PKind.chart:
      drawChart(c.pad, s.chart!, 0, 0, b.w, b.h);
    case PKind.picture || PKind.shape || PKind.line || PKind.other:
      final path = shapePath(s, b.w, b.h), open = openGeom(s.geom) || s.kind == PKind.line;
      if (s.shadow && !open && (s.fill != null || s.image != null)) {
        c.save();
        c.translate(1.5, 2);
        c.fill(path, const PFill.solid(PColor('000000', 0.18)), b.w, b.h);
        c.restore();
      }
      if (s.fill != null && !open) c.fill(path, s.fill!, b.w, b.h);
      if (s.image != null) {
        c.save();
        c.clip(path);
        c.image(s.image!, 0, 0, b.w, b.h, s.crop);
        c.restore();
      }
      if (s.line != null) {
        c.stroke(path, s.line!);
        if (open) _ends(c, path, s.line!);
      }
      if (placeholders && s.ph != null && s.image == null && s.fill == null && s.line == null && (s.text?.isEmpty ?? true)) {
        c.stroke(path, const PLine(PColor('9AA3AF'), 0.75, dash: 'dash'));
      }
  }
  c.restore();
  final t = s.text;
  if (text && t != null && !t.isEmpty) {
    final f = textFrame(s);
    c.save();
    if (f.angle != b.rot) c.rotate(f.angle - b.rot);
    c.translate(f.x, f.y);
    c.text(t, f.w, f.h);
    c.restore();
  }
  c.restore();
}

/// إطار نص الشكل: [angle] درجات حول مركز الشكل، ثم بداية الإطار من المركز، ومقاسه.
({double angle, double x, double y, double w, double h}) textFrame(PShape s) {
  final b = s.box, v = s.text?.vert ?? 'horz';
  var w = b.w, h = b.h;
  if (v != 'horz') (w, h) = (h, w);
  final (l, top, r, bot) = _inside(s.geom, w, h);
  return (angle: b.rot + (b.flipV ? 180 : 0) + (v == 'vert' || v == 'eaVert' ? 90 : (v == 'vert270' ? -90 : 0)), x: -w / 2 + l, y: -h / 2 + top, w: w - l - r, h: h - top - bot);
}

/// مستطيل النص داخل الشكل: البيضوي والمعيّن وغيرهما نصهما في الوسط.
(double, double, double, double) _inside(String g, double w, double h) => switch (g) {
      'ellipse' || 'flowChartConnector' => (w * 0.146, h * 0.146, w * 0.146, h * 0.146),
      'diamond' || 'flowChartDecision' => (w / 4, h / 4, w / 4, h / 4),
      'triangle' => (w / 4, h / 2, w / 4, 0),
      'hexagon' || 'octagon' => (w * 0.1, h * 0.1, w * 0.1, h * 0.1),
      'rightArrow' => (0, h / 4, math.min(w, h) / 4, h / 4),
      'leftArrow' => (math.min(w, h) / 4, h / 4, 0, h / 4),
      'homePlate' => (0, 0, math.min(w, h) / 4, 0),
      'chevron' => (math.min(w, h) / 2, 0, math.min(w, h) / 2, 0),
      'star5' => (w * 0.25, h * 0.38, w * 0.25, h * 0.2),
      'roundRect' => (math.min(w, h) * 0.049, math.min(w, h) * 0.049, math.min(w, h) * 0.049, math.min(w, h) * 0.049),
      _ => (0, 0, 0, 0),
    };

/// رؤوس الأسهم على طرفي الخط.
void _ends(SlideSink c, List<GeoCmd> path, PLine l) {
  if (l.head == 'none' && l.tail == 'none') return;
  List<double> last(GeoCmd g) => g.$2.sublist(g.$2.length - 2);
  final pts = [for (final g in path) if (g.$1 != 'Z') last(g)];
  if (pts.length < 2) return;
  void tip(List<double> at, List<double> from, String kind) {
    if (kind == 'none') return;
    final k = math.max(2.0, l.width) * 3, a = math.atan2(at[1] - from[1], at[0] - from[0]);
    (double, double) p(double back, double side) => (at[0] - math.cos(a) * back - math.sin(a) * side, at[1] - math.sin(a) * back + math.cos(a) * side);
    if (kind == 'oval') return c.pad.circle(at[0], at[1], k / 2, l.color.hex);
    if (kind == 'arrow') return c.pad.line([p(k, k / 2), (at[0], at[1]), p(k, -k / 2)], l.color.hex, l.width);
    c.pad.area([p(k, k / 2), (at[0], at[1]), p(k, -k / 2), if (kind == 'stealth') p(k * 0.6, 0)], l.color.hex);
  }

  // في بوربوينت headEnd بداية الخط و tailEnd نهايته
  tip(pts.first, pts[1], l.head);
  tip(pts.last, pts[pts.length - 2], l.tail);
}

/// ارتفاعات الصفوف الفعلية: المكتوب، أو أكثر إذا النص يحتاج.
List<double> tableHeights(SlideSink c, PTable t, double w) {
  final k = w / math.max(1, t.cols.fold(0.0, (a, b) => a + b));
  return [
    for (final (r, row) in t.rows.indexed)
      row.indexed.fold(t.heights[r], (m, e) {
        final (i, x) = e;
        if (x.covered || x.rows > 1 || x.text.vert != 'horz') return m;
        final cw = t.cols.skip(i).take(x.span).fold(0.0, (a, b) => a + b) * k;
        return math.max(m, c.textHeight(x.text, cw));
      }),
  ];
}

/// أماكن خلايا الجدول الظاهرة داخله (بلا المغطاة): (صف، عمود، يسار، أعلى، عرض، ارتفاع).
List<(int, int, double, double, double, double)> tableRects(SlideSink c, PTable t, double w) {
  final k = w / math.max(1, t.cols.fold(0.0, (a, x) => a + x)), hs = tableHeights(c, t, w);
  double sum(Iterable<double> l) => l.fold(0.0, (a, x) => a + x);
  return [
    for (final (r, row) in t.rows.indexed)
      for (final (i, x) in row.indexed)
        if (!x.covered && i < t.cols.length)
          () {
            final cw = sum(t.cols.skip(i).take(x.span)) * k, from = sum(t.cols.take(i)) * k;
            return (r, i, t.rtl ? w - from - cw : from, sum(hs.take(r)), cw, sum(hs.skip(r).take(x.rows)));
          }(),
  ];
}

void _table(SlideSink c, PTable t, PBox b, bool text) {
  final cells = tableRects(c, t, b.w);
  List<GeoCmd> rect(double x, double y, double w, double h) => [('M', [x, y]), ('L', [x + w, y]), ('L', [x + w, y + h]), ('L', [x, y + h]), ('Z', const [])];
  for (final (r, i, l, y, w, h) in cells) {
    final f = t.rows[r][i].fill;
    if (f != null) c.fill(rect(l, y, w, h), f, w, h);
  }
  for (final (r, i, l, y, w, h) in cells) {
    final x = t.rows[r][i];
    void edge(PLine? p, double x1, double y1, double x2, double y2) {
      if (p != null) c.stroke([('M', [x1, y1]), ('L', [x2, y2])], p);
    }

    edge(x.top, l, y, l + w, y);
    edge(x.bottom, l, y + h, l + w, y + h);
    edge(x.left, t.rtl ? l + w : l, y, t.rtl ? l + w : l, y + h);
    edge(x.right, t.rtl ? l : l + w, y, t.rtl ? l : l + w, y + h);
    if (!text || x.text.isEmpty) continue;
    c.save();
    c.translate(l, y);
    c.text(x.text, w, h);
    c.restore();
  }
}
