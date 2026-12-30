import 'dart:math' as math;

import '../output_style.dart' show outDigits;

/// لوحة رسم بسيطة يفهمها PDF والشاشة معاً، فيظهر الرسم البياني نفسه في المحرر وفي الطباعة.
/// الإحداثيات من أعلى اليسار، والوحدة نقطة.
abstract class DrawPad {
  void rect(double x, double y, double w, double h, String fill);
  void line(List<(double, double)> pts, String color, double width);
  void area(List<(double, double)> pts, String fill, {double opacity = 1});
  void circle(double x, double y, double r, String fill);

  /// قطاع دائرة (من 0 = أعلى، باتجاه عقرب الساعة، بالراديان)، و[hole] نصف قطر الفراغ الداخلي.
  void slice(double x, double y, double r, double hole, double from, double sweep, String fill);

  /// نص مركزه (align 0) أو يساره (-1) أو يمينه (1) عند x، ووسطه العمودي عند y.
  void text(String s, double x, double y, double size, {int align = 0, bool bold = false, String color = '404040', double rotate = 0});
  double textWidth(String s, double size, {bool bold = false});
}

/// نقاط شكل جاهز على مربع 1×1، أو null إذا لم يكن مضلعاً (مستطيل، بيضوي).
List<(double, double)>? shapePoints(String prst) => switch (prst) {
      'triangle' || 'flowChartExtract' => const [(0.5, 0), (1, 1), (0, 1)],
      'rtTriangle' => const [(0, 0), (1, 1), (0, 1)],
      'diamond' || 'flowChartDecision' => const [(0.5, 0), (1, 0.5), (0.5, 1), (0, 0.5)],
      'parallelogram' || 'flowChartInputOutput' => const [(0.25, 0), (1, 0), (0.75, 1), (0, 1)],
      'trapezoid' => const [(0.25, 0), (0.75, 0), (1, 1), (0, 1)],
      'hexagon' => const [(0.25, 0), (0.75, 0), (1, 0.5), (0.75, 1), (0.25, 1), (0, 0.5)],
      'octagon' => const [(0.3, 0), (0.7, 0), (1, 0.3), (1, 0.7), (0.7, 1), (0.3, 1), (0, 0.7), (0, 0.3)],
      'pentagon' => const [(0.5, 0), (1, 0.38), (0.81, 1), (0.19, 1), (0, 0.38)],
      'homePlate' => const [(0, 0), (0.75, 0), (1, 0.5), (0.75, 1), (0, 1)],
      'chevron' => const [(0, 0), (0.7, 0), (1, 0.5), (0.7, 1), (0, 1), (0.3, 0.5)],
      'rightArrow' => const [(0, 0.25), (0.65, 0.25), (0.65, 0), (1, 0.5), (0.65, 1), (0.65, 0.75), (0, 0.75)],
      'leftArrow' => const [(1, 0.25), (0.35, 0.25), (0.35, 0), (0, 0.5), (0.35, 1), (0.35, 0.75), (1, 0.75)],
      'upArrow' => const [(0.25, 1), (0.25, 0.35), (0, 0.35), (0.5, 0), (1, 0.35), (0.75, 0.35), (0.75, 1)],
      'downArrow' => const [(0.25, 0), (0.25, 0.65), (0, 0.65), (0.5, 1), (1, 0.65), (0.75, 0.65), (0.75, 0)],
      'star5' => [for (var i = 0; i < 10; i++) (0.5 + math.sin(i * math.pi / 5) * (i.isEven ? 0.5 : 0.2), 0.5 - math.cos(i * math.pi / 5) * (i.isEven ? 0.5 : 0.2))],
      'plus' => const [(0.33, 0), (0.67, 0), (0.67, 0.33), (1, 0.33), (1, 0.67), (0.67, 0.67), (0.67, 1), (0.33, 1), (0.33, 0.67), (0, 0.67), (0, 0.33), (0.33, 0.33)],
      _ => null,
    };

/// مستطيل بزوايا دائرية كنقاط بالمقاس الحقيقي.
List<(double, double)> roundRectPoints(double x, double y, double w, double h, double r) => [
      for (final (cx, cy, a0) in [(x + w - r, y + r, 0.0), (x + w - r, y + h - r, math.pi / 2), (x + r, y + h - r, math.pi), (x + r, y + r, math.pi * 1.5)])
        for (var i = 0; i <= 8; i++) (cx + math.sin(a0 + i * math.pi / 16) * r, cy - math.cos(a0 + i * math.pi / 16) * r),
    ];

enum ChartType { column, stacked, bar, stackedBar, line, area, pie, doughnut, scatter }

class ChartSeries {
  ChartSeries(this.name, this.values, {this.xs = const [], this.color});
  final String name;
  final List<double?> values;

  /// قيم المحور الأفقي (للنقاط المبعثرة).
  final List<double?> xs;
  final String? color;
}

class ChartModel {
  ChartModel({required this.type, required this.title, required this.cats, required this.series, this.legend = 'b', this.pointColors = const {}, this.percent = false, this.labels = false, this.shares = false, this.palette = chartPalette, this.frame = true, this.fill = true, this.size});
  final ChartType type;
  final String title;
  final List<String> cats;
  final List<ChartSeries> series;

  /// مكان مفتاح الرسم: b / r / t / l أو null.
  final String? legend;

  /// ألوان نقاط بعينها (للدائرة).
  final Map<int, String> pointColors;

  /// مكدّس 100%، وإظهار القيم.
  final bool percent, labels;

  /// النسبة على قطاعات الدائرة.
  final bool shares;

  /// ألوان السمة لما ليس له لون محدد، والإطار والخلفية، وحجم الخط المكتوب في الرسم.
  final List<String> palette;
  final bool frame, fill;
  final double? size;
}

const chartPalette = ['4472C4', 'ED7D31', 'A5A5A5', 'FFC000', '5B9BD5', '70AD47', '264478', '9E480E', '636363', '997300', '255E91', '43682B'];

/// خطوة «جميلة» للمحور (1، 2، 5 × 10^ن) مثل إكسل.
double niceStep(double span, int target) {
  if (span <= 0 || !span.isFinite) return 1;
  final raw = span / target, mag = math.pow(10, (math.log(raw) / math.ln10).floor()).toDouble(), n = raw / mag;
  return (n <= 1 ? 1 : (n <= 2 ? 2 : (n <= 5 ? 5 : 10))) * mag;
}

String _num(double v) {
  final a = v.abs();
  String s;
  if (a >= 1e9) {
    s = '${_short(v / 1e9)}B';
  } else if (a >= 1e6) {
    s = '${_short(v / 1e6)}M';
  } else if (a >= 1000) {
    s = v.round().toString().replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]},');
  } else {
    s = _short(v);
  }
  return outDigits(s);
}

String _short(double v) => v == v.roundToDouble() ? '${v.round()}' : v.toStringAsFixed(v.abs() < 1 ? 3 : 2).replaceFirst(RegExp(r'\.?0+$'), '');

/// يرسم الرسم البياني داخل المستطيل.
void drawChart(DrawPad p, ChartModel m, double x, double y, double w, double h) {
  if (m.fill) p.rect(x, y, w, h, 'FFFFFF');
  if (m.frame) p.line([(x, y), (x + w, y), (x + w, y + h), (x, y + h), (x, y)], 'D0D0D0', 0.75);
  final pad = math.min(w, h) * 0.04;
  var left = x + pad, right = x + w - pad, top = y + pad, bottom = y + h - pad;
  final fs = m.size == null ? (math.min(w, h) * 0.038).clamp(5.5, 11.0).toDouble() : math.min(m.size!, math.max(5.5, math.min(w, h) * 0.055));
  String fit(String s, double max, double size, {bool bold = false}) {
    if (p.textWidth(s, size, bold: bold) <= max) return s;
    var t = s;
    while (t.length > 1 && p.textWidth('$t…', size, bold: bold) > max) {
      t = t.substring(0, t.length - 1);
    }
    return '$t…';
  }

  if (m.title.isNotEmpty) {
    final ts = fs * 1.5;
    p.text(fit(m.title, right - left, ts, bold: true), (left + right) / 2, top + ts * 0.6, ts, bold: true);
    top += ts * 1.7;
  }
  final round = m.type == ChartType.pie || m.type == ChartType.doughnut;
  String color(int i) => (round ? m.pointColors[i] : m.series[i].color) ?? m.palette[i % m.palette.length];
  final names = round ? m.cats : [for (final s in m.series) s.name];
  // مفتاح الرسم
  if (m.legend != null && names.any((n) => n.isNotEmpty) && (round || names.length > 1 || m.title != names.first)) {
    final box = fs * 0.8;
    if (m.legend == 'b' || m.legend == 't') {
      final items = [for (final n in names) fit(outDigits(n), (right - left) * 0.45, fs)];
      final rows = <List<int>>[[]];
      var used = 0.0;
      for (var i = 0; i < items.length; i++) {
        final iw = box * 1.5 + p.textWidth(items[i], fs) + fs * 1.4;
        if (used + iw > right - left && rows.last.isNotEmpty) {
          rows.add([]);
          used = 0;
        }
        rows.last.add(i);
        used += iw;
      }
      final show = rows.take(3).toList();
      final hh = show.length * fs * 1.6;
      var ly = m.legend == 't' ? top + fs * 0.8 : bottom - hh + fs * 0.8;
      for (final r in show) {
        final total = r.fold(0.0, (a, i) => a + box * 1.5 + p.textWidth(items[i], fs) + fs * 1.4) - fs * 1.4;
        // من اليمين لليسار
        var lx = (left + right) / 2 + total / 2;
        for (final i in r) {
          p.rect(lx - box, ly - box / 2, box, box, color(i));
          p.text(items[i], lx - box * 1.5, ly, fs, align: 1);
          lx -= box * 1.5 + p.textWidth(items[i], fs) + fs * 1.4;
        }
        ly += fs * 1.6;
      }
      m.legend == 't' ? top += hh + fs * 0.6 : bottom -= hh + fs * 0.6;
    } else {
      final max = (right - left) * 0.34;
      final n = math.min(names.length, ((bottom - top) / (fs * 1.6)).floor());
      final items = [for (var i = 0; i < n; i++) fit(outDigits(names[i]), max - box * 1.5, fs)];
      final lw = items.fold(0.0, (a, s) => math.max(a, p.textWidth(s, fs))) + box * 1.5;
      final x0 = m.legend == 'l' ? left + lw : right;
      var ly = (top + bottom) / 2 - n * fs * 0.8 + fs * 0.8;
      for (var i = 0; i < n; i++) {
        p.rect(x0 - box, ly - box / 2, box, box, color(i));
        p.text(items[i], x0 - box * 1.5, ly, fs, align: 1);
        ly += fs * 1.6;
      }
      m.legend == 'l' ? left += lw + fs : right -= lw + fs;
    }
  }
  if (m.series.isEmpty || right - left < 8 || bottom - top < 8) return;
  if (round) {
    final v = [for (final a in m.series.first.values) math.max(0.0, a ?? 0)];
    final sum = v.fold(0.0, (a, b) => a + b);
    if (sum <= 0) return;
    final cx = (left + right) / 2, cy = (top + bottom) / 2, r = math.min(right - left, bottom - top) / 2 * 0.94;
    var a = 0.0;
    for (var i = 0; i < v.length; i++) {
      final sw = v[i] / sum * 2 * math.pi;
      if (sw > 0) p.slice(cx, cy, r, m.type == ChartType.doughnut ? r * 0.55 : 0, a, sw, color(i));
      if (m.shares && sw > 0.28) {
        final mid = a + sw / 2, rr = m.type == ChartType.doughnut ? r * 0.78 : r * 0.66;
        p.text(outDigits('${(v[i] / sum * 100).round()}%'), cx + math.sin(mid) * rr, cy - math.cos(mid) * rr, fs, color: 'FFFFFF', bold: true);
      }
      a += sw;
    }
    return;
  }
  final stacked = m.type == ChartType.stacked || m.type == ChartType.stackedBar || (m.type == ChartType.area && m.series.length > 1);
  final horizontal = m.type == ChartType.bar || m.type == ChartType.stackedBar;
  final n = m.type == ChartType.scatter ? 0 : math.max(m.cats.length, m.series.fold(0, (a, s) => math.max(a, s.values.length)));
  double val(int s, int i) {
    final v = i < m.series[s].values.length ? m.series[s].values[i] ?? 0.0 : 0.0;
    if (!m.percent) return v;
    final t = [for (final q in m.series) i < q.values.length ? (q.values[i] ?? 0).abs() : 0.0].fold(0.0, (a, b) => a + b);
    return t == 0 ? 0 : v / t * 100;
  }

  var lo = 0.0, hi = 0.0;
  if (stacked) {
    for (var i = 0; i < n; i++) {
      var pos = 0.0, neg = 0.0;
      for (var s = 0; s < m.series.length; s++) {
        final v = val(s, i);
        v >= 0 ? pos += v : neg += v;
      }
      hi = math.max(hi, pos);
      lo = math.min(lo, neg);
    }
  } else {
    final all = [for (final s in m.series) for (final v in s.values) if (v != null) v];
    if (all.isEmpty) return;
    hi = all.reduce(math.max);
    lo = all.reduce(math.min);
    // إكسل يبدأ من الصفر إلا إذا كان الفرق صغيراً جداً نسبة للقيم في الخطوط والنقاط
    final near = (m.type == ChartType.line || m.type == ChartType.scatter) && lo > 0 && (hi - lo) / hi < 0.166;
    if (!near && lo > 0) lo = 0;
    if (hi < 0) hi = 0;
  }
  if (hi == lo) hi = lo + 1;
  final target = ((horizontal ? (right - left) / 60 : (bottom - top) / (fs * 3)).floor()).clamp(2, 8);
  final step = niceStep(hi - lo, target);
  final aLo = (lo / step).floor() * step;
  var aHi = (hi / step).ceil() * step;
  if (!m.percent && aHi - hi < step * 0.05) aHi += step;
  if (m.percent) aHi = math.min(aHi, 100);
  final ticks = [for (var k = 0; aLo + k * step <= aHi + step * 1e-6; k++) aLo + k * step];
  String tick(double v) => m.percent ? '${_num(v)}%' : _num(v);
  final tw = ticks.fold(0.0, (a, t) => math.max(a, p.textWidth(tick(t), fs)));
  if (horizontal) {
    final cw = math.min((right - left) * 0.35, [for (final c in m.cats) p.textWidth(outDigits(c), fs)].fold(0.0, math.max));
    left += cw + fs * 0.6;
    bottom -= fs * 1.6;
    double px(double v) => left + (v - aLo) / (aHi - aLo) * (right - left);
    for (final t in ticks) {
      p.line([(px(t), top), (px(t), bottom)], 'E3E3E3', 0.5);
      p.text(tick(t), px(t), bottom + fs * 0.9, fs);
    }
    final slot = (bottom - top) / math.max(1, n);
    final skip = math.max(1, (fs * 1.3 / slot).ceil());
    for (var i = 0; i < n; i++) {
      // إكسل يرسم أول فئة في الأسفل
      final y0 = bottom - (i + 1) * slot;
      if (i < m.cats.length && i % skip == 0) p.text(fit(outDigits(m.cats[i]), cw, fs), left - fs * 0.4, y0 + slot / 2, fs, align: 1);
      if (stacked) {
        var pos = 0.0, neg = 0.0;
        for (var s = 0; s < m.series.length; s++) {
          final v = val(s, i), a = v >= 0 ? pos : neg, b = a + v;
          v >= 0 ? pos = b : neg = b;
          p.rect(math.min(px(a), px(b)), y0 + slot * 0.2, (px(b) - px(a)).abs(), slot * 0.6, color(s));
        }
      } else {
        final bh = slot * 0.7 / m.series.length;
        for (var s = 0; s < m.series.length; s++) {
          final v = val(s, i), by = y0 + slot * 0.85 - (s + 1) * bh;
          p.rect(math.min(px(0.0.clamp(aLo, aHi)), px(v)), by, (px(v) - px(0.0.clamp(aLo, aHi))).abs(), bh * 0.94, color(s));
          if (m.labels) p.text(_num(v), px(v) + fs * 0.3, by + bh / 2, fs * 0.9, align: -1);
        }
      }
    }
    p.line([(px(0.0.clamp(aLo, aHi)), top), (px(0.0.clamp(aLo, aHi)), bottom)], '8C8C8C', 0.75);
    return;
  }
  left += tw + fs * 0.7;
  final slotW = (right - left) / math.max(1, n);
  final widest = [for (final c in m.cats) p.textWidth(outDigits(c), fs)].fold(0.0, math.max);
  final tilt = m.type != ChartType.scatter && widest > slotW * 0.96 && n > 1;
  final below = m.type == ChartType.scatter ? fs * 1.6 : (tilt ? math.min(widest * 0.72 + fs, (bottom - top) * 0.32) : fs * 1.7);
  bottom -= below;
  double py(double v) => bottom - (v - aLo) / (aHi - aLo) * (bottom - top);
  for (final t in ticks) {
    p.line([(left, py(t)), (right, py(t))], 'E3E3E3', 0.5);
    p.text(tick(t), left - fs * 0.4, py(t), fs, align: 1);
  }
  final base = py(0.0.clamp(aLo, aHi));
  if (m.type == ChartType.scatter) {
    final xs = [for (final s in m.series) for (final v in s.xs) if (v != null) v];
    if (xs.isEmpty) return;
    var xl = xs.reduce(math.min), xh = xs.reduce(math.max);
    if (xl > 0 && (xh - xl) / xh > 0.166) xl = 0;
    if (xh == xl) xh = xl + 1;
    final st = niceStep(xh - xl, ((right - left) / 60).floor().clamp(2, 8));
    xl = (xl / st).floor() * st;
    xh = (xh / st).ceil() * st;
    double px(double v) => left + (v - xl) / (xh - xl) * (right - left);
    for (var k = 0; xl + k * st <= xh + st * 1e-6; k++) {
      p.text(_num(xl + k * st), px(xl + k * st), bottom + fs * 0.9, fs);
    }
    for (var s = 0; s < m.series.length; s++) {
      final q = m.series[s];
      for (var i = 0; i < q.values.length && i < q.xs.length; i++) {
        if (q.values[i] != null && q.xs[i] != null) p.circle(px(q.xs[i]!), py(q.values[i]!), fs * 0.32, color(s));
      }
    }
    p.line([(left, base), (right, base)], '8C8C8C', 0.75);
    return;
  }
  final skip = tilt ? math.max(1, (fs * 1.25 / slotW).ceil()) : 1;
  for (var i = 0; i < n && i < m.cats.length; i++) {
    if (i % skip != 0) continue;
    final cx = left + (i + 0.5) * slotW;
    final t = outDigits(m.cats[i]);
    tilt ? p.text(fit(t, below / 0.75, fs), cx, bottom + fs * 0.5, fs, align: 1, rotate: -math.pi / 4) : p.text(t, cx, bottom + fs * 0.95, fs);
  }
  switch (m.type) {
    case ChartType.line:
      for (var s = 0; s < m.series.length; s++) {
        var run = <(double, double)>[];
        for (var i = 0; i <= m.series[s].values.length; i++) {
          final v = i < m.series[s].values.length ? m.series[s].values[i] : null;
          if (v == null) {
            if (run.length > 1) p.line(run, color(s), fs * 0.22);
            run = [];
            continue;
          }
          run.add((left + (i + 0.5) * slotW, py(v)));
          if (n <= 60) p.circle(run.last.$1, run.last.$2, fs * 0.3, color(s));
          if (m.labels) p.text(_num(v), run.last.$1, run.last.$2 - fs * 0.9, fs * 0.9);
        }
      }
    case ChartType.area:
      var under = List.filled(n, 0.0);
      for (var s = 0; s < m.series.length; s++) {
        final up = [for (var i = 0; i < n; i++) under[i] + val(s, i)];
        double cx(int i) => left + (i + 0.5) * slotW;
        p.area([for (var i = 0; i < n; i++) (cx(i), py(up[i])), for (var i = n - 1; i >= 0; i--) (cx(i), py(under[i]))], color(s), opacity: 0.85);
        under = up;
      }
    default:
      for (var i = 0; i < n; i++) {
        final x0 = left + i * slotW;
        if (stacked) {
          var pos = 0.0, neg = 0.0;
          for (var s = 0; s < m.series.length; s++) {
            final v = val(s, i), a = v >= 0 ? pos : neg, b = a + v;
            v >= 0 ? pos = b : neg = b;
            p.rect(x0 + slotW * 0.2, math.min(py(a), py(b)), slotW * 0.6, (py(b) - py(a)).abs(), color(s));
          }
        } else {
          final bw = slotW * 0.7 / m.series.length;
          for (var s = 0; s < m.series.length; s++) {
            final v = val(s, i), bx = x0 + slotW * 0.15 + s * bw;
            p.rect(bx, math.min(base, py(v)), bw * 0.94, (py(v) - base).abs(), color(s));
            if (m.labels) p.text(_num(v), bx + bw / 2, math.min(base, py(v)) - fs * 0.7, fs * 0.9);
          }
        }
      }
  }
  p.line([(left, base), (right, base)], '8C8C8C', 0.75);
}
