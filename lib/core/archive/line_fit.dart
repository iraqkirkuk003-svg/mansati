import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// تحديد المكان بلمسة: تضغط على كلمة أو رقم بالكتاب، والبرنامج يلكى السطر/العبارة حولها وحده
/// (بدل رسم مربع باليد). شغل على صورة مصغّرة أبيض وأسود.
class InkMap {
  InkMap(this.ink, this.width, this.height);
  final Uint8List ink; // 1 = حبر
  final int width, height;

  /// من صورة الصفحة: تصغير لعرض ~1000 وتحويل لأبيض وأسود (عتبة حسب إضاءة الصفحة).
  static InkMap fromImage(img.Image page, {int maxWidth = 1000}) {
    final small = page.width > maxWidth ? img.copyResize(page, width: maxWidth) : page;
    final g = img.grayscale(img.Image.from(small));
    final w = g.width, h = g.height;
    final lum = Uint8List(w * h);
    var sum = 0;
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final v = g.getPixel(x, y).r.toInt();
        lum[y * w + x] = v;
        sum += v;
      }
    }
    final mean = sum / (w * h);
    final t = (mean - 60).clamp(60, 170);
    final ink = Uint8List(w * h);
    for (var i = 0; i < lum.length; i++) {
      if (lum[i] < t) ink[i] = 1;
    }
    return InkMap(ink, w, h);
  }

  bool _at(int x, int y) => x >= 0 && y >= 0 && x < width && y < height && ink[y * width + x] == 1;

  /// المربع (نسبي 0..1) للعبارة الي تحت اللمسة [nx],[ny]، أو null إذا ماكو كتابة قريبة.
  /// يلكى مركز السطر (أكثف صف قريب)، ويتوسع لحد ما يخف الحبر (حتى ما يلزم السطر الي فوقه/تحته)،
  /// ويشيل الخطوط الفاصلة وإطار الصفحة. [gap] أكبر فراغ بين كلمات نفس العبارة (نسبة من العرض).
  ({double l, double t, double r, double b})? fitAt(double nx, double ny, {double gap = 0.025}) {
    final cx = (nx * width).round(), cy = (ny * height).round();
    final win = (width * 0.08).round();
    final x0 = (cx - win).clamp(0, width - 1), x1 = (cx + win).clamp(0, width - 1);
    final full = (x1 - x0 + 1) * 0.85; // صف كله حبر = خط فاصل، مو كتابة
    int row(int y) {
      if (y < 0 || y >= height) return 0;
      var n = 0;
      for (var x = x0; x <= x1; x++) {
        if (ink[y * width + x] == 1) n++;
      }
      return n;
    }

    final reach = (height * 0.015).round().clamp(4, 40);
    var peak = 0;
    final rows = <int, int>{};
    for (var y = cy - reach; y <= cy + reach; y++) {
      final r = row(y);
      if (r >= full) continue;
      rows[y] = r;
      if (r > peak) peak = r;
    }
    if (peak == 0) return null;
    // مركز السطر: صف كثيف (80% من الأكثف) والأقرب للمسة
    var y0 = cy;
    var best = 1 << 30;
    for (final e in rows.entries) {
      if (e.value >= peak * 0.8 && (e.key - cy).abs() < best) {
        best = (e.key - cy).abs();
        y0 = e.key;
      }
    }
    final lim = (peak * 0.25).ceil().clamp(1, 1 << 30);
    bool ok(int y) {
      final r = row(y);
      return r >= lim && r < full;
    }

    var top = y0, bottom = y0;
    while (top - 1 >= 0 && ok(top - 1)) {
      top--;
    }
    while (bottom + 1 < height && ok(bottom + 1)) {
      bottom++;
    }
    // الحروف العربية فوق خط الكتابة أكثر: نزيد فوق أكثر من جوه
    final m = ((bottom - top + 1) * 0.45).round() + 1;
    final pad = m > (height * 0.011).round() ? m : (height * 0.011).round();
    for (var i = 0; i < pad; i++) {
      if (top - 1 >= 0 && row(top - 1) < full) top--;
    }
    for (var i = 0; i < (pad * 0.7).round(); i++) {
      if (bottom + 1 < height && row(bottom + 1) < full) bottom++;
    }
    final maxH = (height * 0.06).round();
    if (bottom - top > maxH) {
      top = (y0 - maxH * 2 ~/ 3).clamp(0, height - 1);
      bottom = (y0 + maxH ~/ 3).clamp(0, height - 1);
    }
    final bh = bottom - top + 1;
    bool colInk(int x) {
      if (x < 0 || x >= width) return false;
      var c = 0;
      for (var y = top; y <= bottom; y++) {
        if (ink[y * width + x] == 1) c++;
      }
      return c > 0 && c < bh * 0.9; // إطار طولي كامل = مو كتابة
    }

    final g = (width * gap).round().clamp(6, 200);
    var start = -1;
    for (var d = 0; d < g; d++) {
      if (colInk(cx - d)) {
        start = cx - d;
        break;
      }
      if (colInk(cx + d)) {
        start = cx + d;
        break;
      }
    }
    if (start < 0) return null;
    var left = start, right = start, run = 0;
    for (var x = start - 1; x >= 0 && run < g; x--) {
      if (colInk(x)) {
        left = x;
        run = 0;
      } else {
        run++;
      }
    }
    run = 0;
    for (var x = start + 1; x < width && run < g; x++) {
      if (colInk(x)) {
        right = x;
        run = 0;
      } else {
        run++;
      }
    }
    const p = 3;
    return (
      l: ((left - p) / width).clamp(0.0, 1.0),
      t: (top / height).clamp(0.0, 1.0),
      r: ((right + p) / width).clamp(0.0, 1.0),
      b: (bottom / height).clamp(0.0, 1.0),
    );
  }
}

/// سطر نص بالصفحة: حدوده الطولية وقطعه (كلمات/عبارات مفصولة بفراغ كبير).
class InkLine {
  InkLine(this.top, this.bottom, this.chunks);
  final int top, bottom;
  final List<({int l, int r})> chunks;
}

extension InkLines on InkMap {
  /// أسطر الكتابة من الأعلى لحد [maxY] (نسبة)، والخطوط الفاصلة الكاملة تنشال.
  List<InkLine> lines({double maxY = 0.5, double gap = 0.03}) {
    final yEnd = (height * maxY).round().clamp(1, height);
    final rowInk = List<int>.filled(yEnd, 0);
    for (var y = 0; y < yEnd; y++) {
      var n = 0;
      for (var x = 0; x < width; x++) {
        if (ink[y * width + x] == 1) n++;
      }
      rowInk[y] = n >= width * 0.6 ? 0 : n; // خط فاصل
    }
    final out = <InkLine>[];
    var y = 0;
    while (y < yEnd) {
      if (rowInk[y] == 0) {
        y++;
        continue;
      }
      final top = y;
      var empty = 0;
      var bottom = y;
      while (y < yEnd && empty < 2) {
        if (rowInk[y] > 0) {
          bottom = y;
          empty = 0;
        } else {
          empty++;
        }
        y++;
      }
      if (bottom - top < 5) continue;
      // القطع: أعمدة بيها حبر بهذا السطر، والفراغ الكبير يفصل
      final g = (width * gap).round().clamp(8, 200);
      final bh = bottom - top + 1;
      final chunks = <({int l, int r})>[];
      int? l;
      var r = 0, run = 0;
      for (var x = 0; x < width; x++) {
        var c = 0;
        for (var yy = top; yy <= bottom; yy++) {
          if (ink[yy * width + x] == 1) c++;
        }
        final has = c > 0 && c < bh * 0.9; // إطار طولي = مو كتابة
        if (has) {
          l ??= x;
          r = x;
          run = 0;
        } else if (l != null) {
          run++;
          if (run >= g) {
            if (r - l >= 4) chunks.add((l: l, r: r));
            l = null;
          }
        }
      }
      if (l != null && r - l >= 4) chunks.add((l: l, r: r));
      if (chunks.isNotEmpty) out.add(InkLine(top, bottom, chunks));
    }
    return out;
  }
}
