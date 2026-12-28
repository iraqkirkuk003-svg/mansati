import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// مسح كتابة أو أي شي من الصورة: البكسلات المحددة (القناع) تنملي من الخلفية الي حولها.
///
/// الطريقة (سريعة حتى على صور كبيرة، وتشتغل بالدقة الأصلية):
/// 1. نشتغل بس على المربع الي بيه القناع (مع هامش)، مو على الصورة كلها.
/// 2. القناع يتوسع بكسلين حتى ياخذ أطراف الحروف الناعمة.
/// 3. "دفع وسحب" (push-pull): نصغّر الصورة طبقات ونملي الفراغ من الطبقة الأصغر،
///    فالفراغ الكبير ياخذ لون الخلفية المحيطة كلها مو بس الحافة.
/// 4. تنعيم داخل الفراغ حتى ما يبين تقطيع، وحبيبات خفيفة بنفس خشونة الورق/الخلفية.
/// [mask]: غير صفر = امسح، بنفس أبعاد الصورة (عرض × ارتفاع). البكسلات برا القناع ما تتغير.
/// يمسح المناطق المؤشرة بالقناع. كل منطقة منفصلة (مثلاً شيين بزاويتين متباعدتين) تنعالج لحالها
/// بمربعها الصغير، حتى الذاكرة تبقى قليلة حتى بصور الهاتف الكبيرة (المربع الواحد الي يجمعهم
/// كان يصير بحجم الصورة كلها ويطلّع البرنامج).
img.Image inpaint(img.Image src, Uint8List mask, {int grow = 2, int seed = 7}) {
  final w = src.width, h = src.height;
  final out = img.Image.from(src);
  final regions = maskRegions(mask, w, h);
  if (regions.length <= 1) return _inpaintOne(src, out, mask, grow: grow, seed: seed);
  for (final (x0, y0, x1, y1) in regions) {
    final sub = Uint8List(w * h);
    for (var y = y0; y <= y1; y++) {
      final row = y * w;
      for (var x = x0; x <= x1; x++) {
        sub[row + x] = mask[row + x];
      }
    }
    _inpaintOne(src, out, sub, grow: grow, seed: seed);
  }
  return out;
}

/// مناطق القناع المنفصلة (المربعات). القريبة من بعض (أقل من ~64 بكسل) تنحسب منطقة وحدة.
List<(int, int, int, int)> maskRegions(Uint8List mask, int w, int h) {
  const cell = 32;
  final gw = (w + cell - 1) ~/ cell, gh = (h + cell - 1) ~/ cell;
  final on = List<bool>.filled(gw * gh, false);
  for (var y = 0; y < h; y++) {
    final row = y * w, gy = y ~/ cell;
    for (var x = 0; x < w; x++) {
      if (mask[row + x] != 0) on[gy * gw + x ~/ cell] = true;
    }
  }
  final grown = List<bool>.filled(gw * gh, false);
  for (var y = 0; y < gh; y++) {
    for (var x = 0; x < gw; x++) {
      if (!on[y * gw + x]) continue;
      for (var dy = -2; dy <= 2; dy++) {
        for (var dx = -2; dx <= 2; dx++) {
          final yy = y + dy, xx = x + dx;
          if (yy >= 0 && yy < gh && xx >= 0 && xx < gw) grown[yy * gw + xx] = true;
        }
      }
    }
  }
  final seen = List<bool>.filled(gw * gh, false);
  final out = <(int, int, int, int)>[];
  for (var i = 0; i < gw * gh; i++) {
    if (!grown[i] || seen[i]) continue;
    var minX = gw, minY = gh, maxX = -1, maxY = -1;
    final stack = [i];
    seen[i] = true;
    while (stack.isNotEmpty) {
      final k = stack.removeLast();
      final x = k % gw, y = k ~/ gw;
      if (on[k]) {
        minX = math.min(minX, x);
        maxX = math.max(maxX, x);
        minY = math.min(minY, y);
        maxY = math.max(maxY, y);
      }
      for (final (dx, dy) in const [(1, 0), (-1, 0), (0, 1), (0, -1)]) {
        final xx = x + dx, yy = y + dy;
        if (xx < 0 || yy < 0 || xx >= gw || yy >= gh) continue;
        final j = yy * gw + xx;
        if (grown[j] && !seen[j]) {
          seen[j] = true;
          stack.add(j);
        }
      }
    }
    if (maxX < 0) continue;
    out.add((minX * cell, minY * cell, math.min(w - 1, (maxX + 1) * cell - 1), math.min(h - 1, (maxY + 1) * cell - 1)));
  }
  return out;
}

img.Image _inpaintOne(img.Image src, img.Image out, Uint8List mask, {int grow = 2, int seed = 7}) {
  final w = src.width, h = src.height;
  var x0 = w, y0 = h, x1 = -1, y1 = -1;
  for (var y = 0; y < h; y++) {
    final row = y * w;
    for (var x = 0; x < w; x++) {
      if (mask[row + x] == 0) continue;
      if (x < x0) x0 = x;
      if (x > x1) x1 = x;
      if (y < y0) y0 = y;
      if (y > y1) y1 = y;
    }
  }
  if (x1 < 0) return out;

  // المربع الي نشتغل بيه: القناع + التوسيع + هامش من الخلفية
  final pad = 24 + grow;
  final bx0 = math.max(0, x0 - pad), by0 = math.max(0, y0 - pad);
  final bx1 = math.min(w - 1, x1 + pad), by1 = math.min(h - 1, y1 + pad);
  final cw = bx1 - bx0 + 1, ch = by1 - by0 + 1;

  // القناع داخل المربع، متوسّع
  final hole = Uint8List(cw * ch);
  for (var y = 0; y < ch; y++) {
    for (var x = 0; x < cw; x++) {
      if (mask[(y + by0) * w + (x + bx0)] == 0) continue;
      for (var dy = -grow; dy <= grow; dy++) {
        final yy = y + dy;
        if (yy < 0 || yy >= ch) continue;
        for (var dx = -grow; dx <= grow; dx++) {
          final xx = x + dx;
          if (xx < 0 || xx >= cw || dx * dx + dy * dy > grow * grow) continue;
          hole[yy * cw + xx] = 1;
        }
      }
    }
  }

  final base = _Level(cw, ch);
  var known = 0;
  for (var y = 0; y < ch; y++) {
    for (var x = 0; x < cw; x++) {
      final i = y * cw + x;
      if (hole[i] != 0) continue;
      final p = src.getPixel(x + bx0, y + by0);
      base.r[i] = p.r.toDouble();
      base.g[i] = p.g.toDouble();
      base.b[i] = p.b.toDouble();
      base.a[i] = 1;
      known++;
    }
  }
  if (known == 0) return out; // الصورة كلها ممسوحة: ماكو خلفية ناخذ منها

  // ورق/خلفية سادة (مثل المستندات): الكتابة والخطوط الغامقة الي حول المكان ما ناخذ منها لون،
  // وإلا يطلع ظل رمادي مكان الممسوح. (بالصور العادية ما نسوي هذا حتى ما نضيّع ألوان حقيقية)
  final hist = List<int>.filled(256, 0);
  for (var i = 0; i < base.a.length; i++) {
    if (base.a[i] > 0) hist[_luma(base, i).round().clamp(0, 255)]++;
  }
  var acc = 0, med = 0;
  for (var v = 0; v < 256; v++) {
    acc += hist[v];
    if (acc * 2 >= known) {
      med = v;
      break;
    }
  }
  var near = 0;
  for (var v = math.max(0, med - 25); v <= math.min(255, med + 25); v++) {
    near += hist[v];
  }
  // خشونة الخلفية (حبيبات الورق): من الفرق بين كل بكسل معروف والي جنبه
  var sumSq = 0.0, pairs = 0;
  for (var y = 0; y < ch; y++) {
    for (var x = 0; x + 1 < cw; x++) {
      final i = y * cw + x;
      if (base.a[i] == 0 || base.a[i + 1] == 0) continue;
      final d = _luma(base, i) - _luma(base, i + 1);
      // نتجاهل الحواف الحادة (خطوط، كتابة ثانية) حتى ما تتحسب خشونة
      if (d.abs() > 40) continue;
      sumSq += d * d;
      pairs++;
    }
  }
  final grain = pairs == 0 ? 0.0 : math.min(10.0, math.sqrt(sumSq / pairs / 2));

  // سادة = أغلب المحيط بنفس الإضاءة وبدون ملمس واضح (ورق، جدار أملس)
  // (نص بالمستند: سطر كتابة جنب المكان ياخذ لحد نص المحيط، فالحد 50% مو 70%؛ وإلا ينسخ كلمات جيرانه مكان الممسوح)
  final plain = near >= known * 0.5 && grain < 5.5;
  if (plain) {
    // بقايا الكتابة: أطراف الحروف/الختم الغامقة الملاصقة للمكان (برّه التلوين بشوية) تنضم للمسح،
    // لحد 5 بكسل، وحافة باهتة بكسل وحد. (قبل: تبقى ظلال/حواف رمادية حول الممسوح)
    double lumAt(int x, int y) => _px(src, x + bx0, y + by0);
    for (var step = 0; step < 6; step++) {
      final add = <int>[];
      for (var y = 0; y < ch; y++) {
        for (var x = 0; x < cw; x++) {
          final i = y * cw + x;
          if (hole[i] != 0) continue;
          final touch = (x > 0 && hole[i - 1] != 0) || (x + 1 < cw && hole[i + 1] != 0) || (y > 0 && hole[i - cw] != 0) || (y + 1 < ch && hole[i + cw] != 0);
          if (!touch) continue;
          final l = lumAt(x, y);
          if (l < med - 30 || (step == 0 && l < med - 12)) add.add(i);
        }
      }
      if (add.isEmpty) break;
      for (final i in add) {
        if (base.a[i] > 0) known--;
        hole[i] = 1;
        base.a[i] = 0;
      }
    }
    if (known <= 0) return out;
    // ورق: نسخ ملمس ورق حقيقي من جنب المكان (بدون كتابة)، وإذا ما لگينا: التعبئة الناعمة تحت
    if (_shiftFill(src, out, hole, cw, ch, bx0, by0, paper: med.toDouble())) {
      _reconnectLines(src, hole, cw, ch, bx0, by0, out);
      return out;
    }
  }
  // صورة عادية (سماء، عشب، جدار، قماش...): نملي بقطعة حقيقية من نفس الصورة تشبه المحيط،
  // وندمج حوافها بدون فرق لون، فيبقى الملمس (حبيبات العشب، الأفق...) طبيعي مو ممسوح.
  if (!plain && _shiftFill(src, out, hole, cw, ch, bx0, by0)) return out;
  if (plain) {
    for (var i = 0; i < base.a.length; i++) {
      if (base.a[i] > 0 && _luma(base, i) < med - 40) base.a[i] = 0;
    }
  }



  _pushPull(base);

  // تنعيم داخل الفراغ (الحافة ثابتة من الخلفية الحقيقية)
  final holes = <int>[for (var i = 0; i < hole.length; i++) if (hole[i] != 0) i];
  final iters = holes.length > 2000000 ? 8 : (holes.length > 400000 ? 15 : 30);
  for (var it = 0; it < iters; it++) {
    for (final i in holes) {
      final x = i % cw, y = i ~/ cw;
      var n = 0, r = 0.0, g = 0.0, b = 0.0;
      void add(int j) {
        r += base.r[j];
        g += base.g[j];
        b += base.b[j];
        n++;
      }

      if (x > 0) add(i - 1);
      if (x + 1 < cw) add(i + 1);
      if (y > 0) add(i - cw);
      if (y + 1 < ch) add(i + cw);
      base.r[i] = r / n;
      base.g[i] = g / n;
      base.b[i] = b / n;
    }
  }

  // خطوط الجداول والتسطير الي تعبر المكان الممسوح: نوصلها من الجهتين (أفقي وعمودي)
  final lineFixed = _reconnectLines(src, hole, cw, ch, bx0, by0, out);

  final rnd = math.Random(seed);
  double gauss() {
    final u = math.max(1e-9, rnd.nextDouble()), v = rnd.nextDouble();
    return math.sqrt(-2 * math.log(u)) * math.cos(2 * math.pi * v);
  }

  for (final i in holes) {
    if (lineFixed.contains(i)) continue;
    final n = grain == 0 ? 0.0 : gauss() * grain;
    out.setPixelRgb(
      i % cw + bx0,
      i ~/ cw + by0,
      (base.r[i] + n).round().clamp(0, 255),
      (base.g[i] + n).round().clamp(0, 255),
      (base.b[i] + n).round().clamp(0, 255),
    );
  }
  return out;
}

/// تعبئة بالنقل: ندوّر بالصورة على إزاحة (dx,dy) تكون المنطقة الي هناك تشبه محيط المكان الممسوح
/// (مقارنة حلقة 8 بكسل حوله)، ننسخها، ونصحح فرق اللون بالحواف بتدرج ناعم (دمج سلس).
/// يرجع false إذا ماكو مكان مناسب (مثلاً المكان الممسوح كبير جداً أو عند كل الحواف).
/// [paper]: لون الورق (المستندات): القطعة المنسوخة لازم بدون كتابة أو خطوط (أغمق من الورق بوضوح).
bool _shiftFill(img.Image src, img.Image out, Uint8List hole, int cw, int ch, int bx0, int by0, {double? paper}) {
  final w = src.width, h = src.height;
  var hx0 = cw, hy0 = ch, hx1 = -1, hy1 = -1;
  for (var y = 0; y < ch; y++) {
    for (var x = 0; x < cw; x++) {
      if (hole[y * cw + x] == 0) continue;
      if (x < hx0) hx0 = x;
      if (x > hx1) hx1 = x;
      if (y < hy0) hy0 = y;
      if (y > hy1) hy1 = y;
    }
  }
  if (hx1 < 0) return false;
  final hw = hx1 - hx0 + 1, hh = hy1 - hy0 + 1;
  // حلقة 8 بكسل حول المكان (داخل المربع المقصوص)
  var ring = Uint8List.fromList(hole);
  for (var it = 0; it < 8; it++) {
    final next = Uint8List.fromList(ring);
    for (var y = 0; y < ch; y++) {
      for (var x = 0; x < cw; x++) {
        if (ring[y * cw + x] != 0) continue;
        if ((x > 0 && ring[y * cw + x - 1] != 0) ||
            (x + 1 < cw && ring[y * cw + x + 1] != 0) ||
            (y > 0 && ring[(y - 1) * cw + x] != 0) ||
            (y + 1 < ch && ring[(y + 1) * cw + x] != 0)) {
          next[y * cw + x] = 1;
        }
      }
    }
    ring = next;
  }
  final ringPts = <int>[], holePts = <int>[];
  var k = 0;
  // ورق: الكتابة والخطوط بالحلقة ما تنحسب (نطابق الورق بس، والخطوط تنوصل بعدين)
  bool inkAt(int i) => paper != null && _px(src, i % cw + bx0, i ~/ cw + by0) < paper - 35;
  for (var i = 0; i < hole.length; i++) {
    if (hole[i] != 0) {
      if (k++ % 7 == 0) holePts.add(i);
    } else if (ring[i] != 0 && (i % cw + i ~/ cw) % 2 == 0 && !inkAt(i)) {
      ringPts.add(i);
    }
  }
  if (ringPts.isEmpty) return false;

  // نافذة البحث (حتى ضعف حجم المكان)
  // ورق: الملمس القريب يكفي (نافذة أصغر = أسرع بالصور الكبيرة)
  final int reach = paper != null ? math.min(math.max<int>(hw, hh) + 150, 900) : math.min(2 * math.max<int>(hw, hh), 1600);
  final int wx0 = math.max(0, bx0 - reach), wy0 = math.max(0, by0 - reach);
  final int wx1 = math.min(w - 1, bx0 + cw - 1 + reach), wy1 = math.min(h - 1, by0 + ch - 1 + reach);
  final ww = wx1 - wx0 + 1, wh = wy1 - wy0 + 1;
  final rgb = Uint8List(ww * wh * 3);
  for (var y = 0; y < wh; y++) {
    for (var x = 0; x < ww; x++) {
      final p = src.getPixel(x + wx0, y + wy0);
      final j = (y * ww + x) * 3;
      rgb[j] = p.r.toInt();
      rgb[j + 1] = p.g.toInt();
      rgb[j + 2] = p.b.toInt();
    }
  }
  // موقع بكسل من المربع المقصوص داخل النافذة
  int at(int i, int dx, int dy) => (((i ~/ cw) + by0 - wy0 + dy) * ww + (i % cw) + bx0 - wx0 + dx) * 3;
  bool inside(int dx, int dy) =>
      bx0 + dx >= wx0 && by0 + dy >= wy0 && bx0 + cw - 1 + dx <= wx1 && by0 + ch - 1 + dy <= wy1;
  bool overlaps(int dx, int dy) {
    for (final i in holePts) {
      final x = i % cw + dx, y = i ~/ cw + dy;
      if (x >= 0 && y >= 0 && x < cw && y < ch && hole[y * cw + x] != 0) return true;
    }
    return false;
  }

  double score(int dx, int dy, double limit) {
    var sum = 0.0;
    for (var n = 0; n < ringPts.length; n++) {
      final i = ringPts[n];
      final a = at(i, 0, 0), b = at(i, dx, dy);
      final dr = rgb[a] - rgb[b], dg = rgb[a + 1] - rgb[b + 1], db = rgb[a + 2] - rgb[b + 2];
      sum += dr * dr + dg * dg + db * db;
      if (sum > limit) return double.infinity; // أسوأ من الأفضل: نوقف بكير
    }
    return sum;
  }

  // بحث خشن (حد أقصى ~50×50 احتمال) ثم تدقيق حول الأفضل بخطوات تتصغر
  int step = math.max(2, math.max(math.min(hw, hh) ~/ 8, (2 * reach) ~/ 50));
  var best = double.infinity, bdx = 0, bdy = 0;
  bool inky(int dx, int dy) {
    if (paper == null) return false;
    var bad = 0;
    for (final i in holePts) {
      final b = at(i, dx, dy);
      if (0.299 * rgb[b] + 0.587 * rgb[b + 1] + 0.114 * rgb[b + 2] < paper - 35) {
        bad++;
        if (bad > 0) return true;
      }
    }
    return false;
  }

  void tryAt(int dx, int dy) {
    if ((dx == 0 && dy == 0) || !inside(dx, dy) || overlaps(dx, dy) || inky(dx, dy)) return;
    final sc = score(dx, dy, best);
    if (sc < best) {
      best = sc;
      bdx = dx;
      bdy = dy;
    }
  }

  for (var dy = -reach; dy <= reach; dy += step) {
    for (var dx = -reach; dx <= reach; dx += step) {
      tryAt(dx, dy);
    }
  }
  if (best == double.infinity) return false;
  while (step > 1) {
    step = (step + 1) ~/ 2;
    final cx = bdx, cy = bdy;
    for (var dy = cy - step; dy <= cy + step; dy += step) {
      for (var dx = cx - step; dx <= cx + step; dx += step) {
        tryAt(dx, dy);
      }
    }
  }

  // دمج سلس: فرق اللون بين الأصل والمنسوخ بالحواف ينتشر بنعومة لداخل المكان
  final d = _Level(cw, ch);
  for (var i = 0; i < hole.length; i++) {
    if (hole[i] != 0) continue;
    final a = at(i, 0, 0), b = at(i, bdx, bdy);
    // ورق: فرق اللون من الورق بس (مو من كتابة/خط جنب المكان، وإلا يطلع ظل)
    if (paper != null) {
      final la = 0.299 * rgb[a] + 0.587 * rgb[a + 1] + 0.114 * rgb[a + 2];
      final lb = 0.299 * rgb[b] + 0.587 * rgb[b + 1] + 0.114 * rgb[b + 2];
      if (la < paper - 35 || lb < paper - 35) continue;
    }
    d.r[i] = (rgb[a] - rgb[b]).toDouble();
    d.g[i] = (rgb[a + 1] - rgb[b + 1]).toDouble();
    d.b[i] = (rgb[a + 2] - rgb[b + 2]).toDouble();
    d.a[i] = 1;
  }
  _pushPull(d);
  final holes = <int>[for (var i = 0; i < hole.length; i++) if (hole[i] != 0) i];
  for (var it = 0; it < 30; it++) {
    for (final i in holes) {
      final x = i % cw, y = i ~/ cw;
      var n = 0, r = 0.0, g = 0.0, b = 0.0;
      for (final j in [if (x > 0) i - 1, if (x + 1 < cw) i + 1, if (y > 0) i - cw, if (y + 1 < ch) i + cw]) {
        r += d.r[j];
        g += d.g[j];
        b += d.b[j];
        n++;
      }
      d.r[i] = r / n;
      d.g[i] = g / n;
      d.b[i] = b / n;
    }
  }
  for (final i in holes) {
    final b = at(i, bdx, bdy);
    out.setPixelRgb(i % cw + bx0, i ~/ cw + by0, (rgb[b] + d.r[i]).round().clamp(0, 255),
        (rgb[b + 1] + d.g[i]).round().clamp(0, 255), (rgb[b + 2] + d.b[i]).round().clamp(0, 255));
  }
  return true;
}

double _px(img.Image im, int x, int y) {
  final p = im.getPixel(x, y);
  return 0.299 * p.r + 0.587 * p.g + 0.114 * p.b;
}

/// هل البكسلات من (x,y) باتجاه (dx,dy) جزء من خط رفيع غامق (أغمق من الي فوگه وجوه بوضوح)؟
/// [n] طويل (28 بكسل) حتى سطر كتابة أو حرف ممدود ما ينحسب خط جدول ويترسم مكان الممسوح.
bool _lineSide(img.Image im, int x, int y, int dx, int dy, {int n = 28}) {
  var dark = 0;
  for (var k = 0; k < n; k++) {
    final xx = x + dx * k, yy = y + dy * k;
    if (xx < 0 || yy < 0 || xx >= im.width || yy >= im.height) return false;
    final v = _px(im, xx, yy);
    // الجيران بالاتجاه العمودي على الخط: خط رفيع = أغمق من الجهتين (فوگ وجوه). حافة سطر كتابة
    // (فوگها ورق وجوها حروف) مو خط، وإلا ينرسم خط مكان الكلمة الممسوحة
    double side(List<int> offs) {
      var t = 0.0, n = 0;
      for (final o in offs) {
        final nx = xx + (dy != 0 ? o : 0), ny = yy + (dx != 0 ? o : 0);
        if (nx >= 0 && ny >= 0 && nx < im.width && ny < im.height) {
          t += _px(im, nx, ny);
          n++;
        }
      }
      return n == 0 ? -1 : t / n;
    }

    final a = side(const [-5, -4]), b = side(const [4, 5]);
    if (a < 0 || b < 0) return false;
    if (math.min(a, b) - v > 25) dark++;
  }
  return dark >= n - 4;
}

/// يوصل الخطوط المقطوعة بالمكان الممسوح: إذا خط غامق يدخل من جهة ويطلع من الجهة الثانية
/// بنفس الصف (أو العمود)، نرسمه بين الجهتين بتدرّج لون الطرفين. يرجع البكسلات الي انرسمت.
Set<int> _reconnectLines(img.Image src, Uint8List hole, int cw, int ch, int bx0, int by0, img.Image out) {
  final done = <int>{};
  void fill(int i0, int len, int step, int ax, int ay, int bx, int by) {
    final a = src.getPixel(ax, ay), b = src.getPixel(bx, by);
    for (var k = 0; k < len; k++) {
      final t = (k + 1) / (len + 1);
      final i = i0 + k * step;
      out.setPixelRgb(i % cw + bx0, i ~/ cw + by0, (a.r * (1 - t) + b.r * t).round(), (a.g * (1 - t) + b.g * t).round(),
          (a.b * (1 - t) + b.b * t).round());
      done.add(i);
    }
  }

  // أفقي
  for (var y = 0; y < ch; y++) {
    var x = 0;
    while (x < cw) {
      if (hole[y * cw + x] == 0) {
        x++;
        continue;
      }
      final s = x;
      while (x < cw && hole[y * cw + x] != 0) {
        x++;
      }
      final e = x - 1;
      final gx0 = s + bx0 - 1, gx1 = e + bx0 + 1, gy = y + by0;
      if (gx0 >= 0 && gx1 < src.width && _lineSide(src, gx0, gy, -1, 0) && _lineSide(src, gx1, gy, 1, 0)) {
        fill(y * cw + s, e - s + 1, 1, gx0, gy, gx1, gy);
      }
    }
  }
  // عمودي
  for (var x = 0; x < cw; x++) {
    var y = 0;
    while (y < ch) {
      if (hole[y * cw + x] == 0) {
        y++;
        continue;
      }
      final s = y;
      while (y < ch && hole[y * cw + x] != 0) {
        y++;
      }
      final e = y - 1;
      final gy0 = s + by0 - 1, gy1 = e + by0 + 1, gx = x + bx0;
      if (gy0 >= 0 && gy1 < src.height && _lineSide(src, gx, gy0, 0, -1) && _lineSide(src, gx, gy1, 0, 1)) {
        fill(s * cw + x, e - s + 1, cw, gx, gy0, gx, gy1);
      }
    }
  }
  return done;
}

double _luma(_Level l, int i) => 0.299 * l.r[i] + 0.587 * l.g[i] + 0.114 * l.b[i];

class _Level {
  _Level(this.w, this.h)
      : r = Float32List(w * h),
        g = Float32List(w * h),
        b = Float32List(w * h),
        a = Float32List(w * h);
  final int w, h;
  final Float32List r, g, b, a;
}

/// يملي البكسلات الي وزنها أقل من 1 من الطبقات الأصغر (سحب ثم دفع).
void _pushPull(_Level base) {
  final levels = <_Level>[base];
  while (levels.last.w > 1 || levels.last.h > 1) {
    final p = levels.last;
    final q = _Level((p.w + 1) >> 1, (p.h + 1) >> 1);
    for (var y = 0; y < q.h; y++) {
      for (var x = 0; x < q.w; x++) {
        var sa = 0.0, sr = 0.0, sg = 0.0, sb = 0.0;
        for (var dy = 0; dy < 2; dy++) {
          final yy = 2 * y + dy;
          if (yy >= p.h) continue;
          for (var dx = 0; dx < 2; dx++) {
            final xx = 2 * x + dx;
            if (xx >= p.w) continue;
            final i = yy * p.w + xx;
            final a = p.a[i];
            if (a == 0) continue;
            sa += a;
            sr += p.r[i] * a;
            sg += p.g[i] * a;
            sb += p.b[i] * a;
          }
        }
        if (sa == 0) continue;
        final j = y * q.w + x;
        q.r[j] = sr / sa;
        q.g[j] = sg / sa;
        q.b[j] = sb / sa;
        q.a[j] = math.min(1.0, sa);
      }
    }
    levels.add(q);
  }
  for (var k = levels.length - 2; k >= 0; k--) {
    final p = levels[k], q = levels[k + 1];
    for (var y = 0; y < p.h; y++) {
      for (var x = 0; x < p.w; x++) {
        final i = y * p.w + x;
        final a = p.a[i];
        if (a >= 1) continue;
        // قيمة الطبقة الأصغر بنفس المكان (تقريب خطي بين 4 بكسلات)
        final fx = ((x + 0.5) / 2 - 0.5).clamp(0.0, (q.w - 1).toDouble());
        final fy = ((y + 0.5) / 2 - 0.5).clamp(0.0, (q.h - 1).toDouble());
        final ix = fx.floor(), iy = fy.floor();
        final ix1 = math.min(ix + 1, q.w - 1), iy1 = math.min(iy + 1, q.h - 1);
        final tx = fx - ix, ty = fy - iy;
        double lerp(Float32List c) {
          final top = c[iy * q.w + ix] * (1 - tx) + c[iy * q.w + ix1] * tx;
          final bot = c[iy1 * q.w + ix] * (1 - tx) + c[iy1 * q.w + ix1] * tx;
          return top * (1 - ty) + bot * ty;
        }

        p.r[i] = p.r[i] * a + lerp(q.r) * (1 - a);
        p.g[i] = p.g[i] * a + lerp(q.g) * (1 - a);
        p.b[i] = p.b[i] * a + lerp(q.b) * (1 - a);
        p.a[i] = 1;
      }
    }
  }
}

/// قناع من خطوط فرشاة (نقاط بنسبة 0..1 وعرض بنسبة من عرض الصورة).
Uint8List maskFromStrokes(int w, int h, List<List<(double, double)>> strokes, double brush) {
  final m = Uint8List(w * h);
  final r = (brush * w / 2).clamp(1, 1200).toDouble();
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
        final steps = (dist / math.max(1.0, r / 2)).ceil();
        for (var k = 1; k < steps; k++) {
          dot(px + (x - px) * k / steps, py + (y - py) * k / steps);
        }
      }
    }
  }
  return m;
}
