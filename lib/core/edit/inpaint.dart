import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// مسح كتابة أو أي شي من الصورة: البكسلات المحددة (القناع) تنملي من الي حولها
/// طبقة طبقة من الحافة للداخل، فتختفي الكتابة وتصير الخلفية مكانها بشكل طبيعي.
/// [mask]: 1 = امسح، بنفس أبعاد الصورة (عرض × ارتفاع).
img.Image inpaint(img.Image src, Uint8List mask) {
  final w = src.width, h = src.height;
  final out = img.Image.from(src);
  final m = Uint8List.fromList(mask);
  var remaining = 0;
  for (final v in m) {
    if (v != 0) remaining++;
  }
  var guard = 0;
  while (remaining > 0 && guard < 4000) {
    guard++;
    final fill = <(int, double, double, double)>[];
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final i = y * w + x;
        if (m[i] == 0) continue;
        var n = 0.0, r = 0.0, g = 0.0, b = 0.0;
        for (var dy = -2; dy <= 2; dy++) {
          final yy = y + dy;
          if (yy < 0 || yy >= h) continue;
          for (var dx = -2; dx <= 2; dx++) {
            final xx = x + dx;
            if (xx < 0 || xx >= w || (dx == 0 && dy == 0)) continue;
            if (m[yy * w + xx] != 0) continue;
            // الأقرب وزنه أكبر
            final wt = 1.0 / (dx * dx + dy * dy);
            final p = out.getPixel(xx, yy);
            r += p.r * wt;
            g += p.g * wt;
            b += p.b * wt;
            n += wt;
          }
        }
        if (n > 0) fill.add((i, r / n, g / n, b / n));
      }
    }
    if (fill.isEmpty) break;
    for (final (i, r, g, b) in fill) {
      out.setPixelRgb(i % w, i ~/ w, r.round(), g.round(), b.round());
      m[i] = 0;
      remaining--;
    }
  }
  return out;
}

/// قناع من خطوط فرشاة (نقاط بنسبة 0..1 وعرض بنسبة من عرض الصورة).
Uint8List maskFromStrokes(int w, int h, List<List<(double, double)>> strokes, double brush) {
  final m = Uint8List(w * h);
  final r = (brush * w / 2).clamp(1, 400).toDouble();
  void dot(double cx, double cy) {
    final x0 = (cx - r).floor().clamp(0, w - 1), x1 = (cx + r).ceil().clamp(0, w - 1);
    final y0 = (cy - r).floor().clamp(0, h - 1), y1 = (cy + r).ceil().clamp(0, h - 1);
    for (var y = y0; y <= y1; y++) {
      for (var x = x0; x <= x1; x++) {
        final dx = x - cx, dy = y - cy;
        if (dx * dx + dy * dy <= r * r) m[y * w + x] = 1;
      }
    }
  }

  for (final s in strokes) {
    for (var i = 0; i < s.length; i++) {
      final (x, y) = (s[i].$1 * w, s[i].$2 * h);
      dot(x, y);
      if (i > 0) {
        final (px, py) = (s[i - 1].$1 * w, s[i - 1].$2 * h);
        final dist = ((x - px).abs() + (y - py).abs());
        final steps = (dist / (r / 2)).ceil();
        for (var k = 1; k < steps; k++) {
          dot(px + (x - px) * k / steps, py + (y - py) * k / steps);
        }
      }
    }
  }
  return m;
}
