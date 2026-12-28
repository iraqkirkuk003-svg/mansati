import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// تدوير دقيق للصور (طلب عباس 28 ديسمبر 2026): أي زاوية بدقة عُشر درجة، بنفس اتجاه المعاينة
/// (الموجب = مع عقارب الساعة)، والزوايا الفارغة تنملي بلون الورق، أو تنقص.

/// لون حافة الصورة (الورق/الخلفية): المتوسط لأطراف الصورة.
img.ColorRgb8 edgeColor(img.Image src) {
  var r = 0, g = 0, b = 0, n = 0;
  void add(int x, int y) {
    final p = src.getPixel(x, y);
    r += p.r.toInt();
    g += p.g.toInt();
    b += p.b.toInt();
    n++;
  }

  final stepX = math.max(1, src.width ~/ 200), stepY = math.max(1, src.height ~/ 200);
  for (var x = 0; x < src.width; x += stepX) {
    add(x, 0);
    add(x, src.height - 1);
  }
  for (var y = 0; y < src.height; y += stepY) {
    add(0, y);
    add(src.width - 1, y);
  }
  return n == 0 ? img.ColorRgb8(255, 255, 255) : img.ColorRgb8(r ~/ n, g ~/ n, b ~/ n);
}

/// أكبر مستطيل بنفس نسبة الصورة داخل الصورة بعد تدويرها [deg] درجة (للقص بدون زوايا فارغة).
(double, double) innerCropSize(double w, double h, double deg) {
  final a = (deg.abs() % 180) * math.pi / 180;
  final c = math.cos(a).abs(), s = math.sin(a).abs();
  final k = math.min(w / (w * c + h * s), h / (w * s + h * c));
  return (w * k, h * k);
}

/// يدوّر [src] بزاوية [deg] (مع عقارب الساعة) بتنعيم ثنائي (bilinear)، والصورة الجديدة تشمل الصورة كلها.
/// [crop]: يقص لأكبر مستطيل بنفس النسبة بدون زوايا فارغة. [bg]: لون الزوايا (بدونه لون حافة الصورة).
img.Image rotateFine(img.Image src, double deg, {bool crop = false, img.Color? bg}) {
  final rgb = src.numChannels == 3 && src.format == img.Format.uint8 ? src : src.convert(numChannels: 3, format: img.Format.uint8);
  if (deg.abs() < 0.005) return img.Image.from(rgb);
  final w = rgb.width, h = rgb.height;
  final a = deg * math.pi / 180, c = math.cos(a), s = math.sin(a);
  var ow = (w * c.abs() + h * s.abs()).ceil(), oh = (w * s.abs() + h * c.abs()).ceil();
  var offX = 0.0, offY = 0.0;
  if (crop) {
    final (cw, ch) = innerCropSize(w.toDouble(), h.toDouble(), deg);
    final nw = math.max(1, cw.floor()), nh = math.max(1, ch.floor());
    offX = (ow - nw) / 2;
    offY = (oh - nh) / 2;
    ow = nw;
    oh = nh;
  }
  final fill = bg ?? edgeColor(rgb);
  final fr = fill.r.toInt(), fg = fill.g.toInt(), fb = fill.b.toInt();
  final sp = rgb.getBytes(order: img.ChannelOrder.rgb);
  final out = Uint8List(ow * oh * 3);
  // مركز الصورة الجديدة (بالإحداثيات الكاملة قبل القص) ومركز الأصل
  final fullW = (w * c.abs() + h * s.abs()).ceil(), fullH = (w * s.abs() + h * c.abs()).ceil();
  final cx2 = fullW / 2, cy2 = fullH / 2, cx = w / 2, cy = h / 2;
  var o = 0;
  for (var y = 0; y < oh; y++) {
    final dy = y + offY + 0.5 - cy2;
    // العكس: نقطة الإخراج ← نقطة الأصل
    var sx = cx + (offX + 0.5 - cx2) * c + dy * s - 0.5;
    var sy = cy - (offX + 0.5 - cx2) * s + dy * c - 0.5;
    for (var x = 0; x < ow; x++, sx += c, sy -= s, o += 3) {
      final x0 = sx.floor(), y0 = sy.floor();
      if (x0 < -1 || y0 < -1 || x0 >= w || y0 >= h) {
        out[o] = fr;
        out[o + 1] = fg;
        out[o + 2] = fb;
        continue;
      }
      final fx = sx - x0, fy = sy - y0;
      var r = 0.0, g = 0.0, b = 0.0;
      void tap(int xx, int yy, double wt) {
        if (wt == 0) return;
        if (xx < 0 || yy < 0 || xx >= w || yy >= h) {
          r += fr * wt;
          g += fg * wt;
          b += fb * wt;
          return;
        }
        final i = (yy * w + xx) * 3;
        r += sp[i] * wt;
        g += sp[i + 1] * wt;
        b += sp[i + 2] * wt;
      }

      tap(x0, y0, (1 - fx) * (1 - fy));
      tap(x0 + 1, y0, fx * (1 - fy));
      tap(x0, y0 + 1, (1 - fx) * fy);
      tap(x0 + 1, y0 + 1, fx * fy);
      out[o] = (r + 0.5).toInt().clamp(0, 255);
      out[o + 1] = (g + 0.5).toInt().clamp(0, 255);
      out[o + 2] = (b + 0.5).toInt().clamp(0, 255);
    }
  }
  return img.Image.fromBytes(width: ow, height: oh, bytes: out.buffer, numChannels: 3, order: img.ChannelOrder.rgb);
}

/// تدوير 90 درجة (مضبوط بدون تنعيم) [quarter] مرات مع عقارب الساعة، وبعدها الزاوية الدقيقة.
img.Image rotateImage(img.Image src, int quarter, double fineDeg, {bool crop = false}) {
  var im = src;
  final q = ((quarter % 4) + 4) % 4;
  if (q != 0) im = img.copyRotate(im, angle: 90 * q);
  return fineDeg.abs() < 0.005 ? im : rotateFine(im, fineDeg, crop: crop);
}

/// ميلان الكتابة/الخطوط بالصورة: الزاوية (درجة، بين ±[maxDeg]) الي تعدّلها لو تدورت بيها بـ [rotateFine].
/// الطريقة: نقاط الكتابة الغامقة، ولكل زاوية نحسب شكد الأسطر تتجمع بصفوف (أعلى = أعدل).
double detectSkew(img.Image src, {double maxDeg = 20}) {
  // نصغّرها (سرعة) ونطلع النقاط الغامقة
  final scale = math.min(1.0, 900 / math.max(src.width, src.height));
  final sm = scale < 1 ? img.copyResize(src, width: (src.width * scale).round(), height: (src.height * scale).round()) : src;
  final w = sm.width, h = sm.height;
  final lum = Float64List(w * h);
  final hist = List<int>.filled(256, 0);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final p = sm.getPixel(x, y);
      final l = 0.299 * p.r + 0.587 * p.g + 0.114 * p.b;
      lum[y * w + x] = l;
      hist[l.round().clamp(0, 255)]++;
    }
  }
  // لون الورق = الوسيط (مو المعدل: حواف الصورة الغامقة ما تأثر)
  var acc = 0, median = 255;
  for (var i = 0; i < 256; i++) {
    acc += hist[i];
    if (acc * 2 >= w * h) {
      median = i;
      break;
    }
  }
  final dark = median - 45.0;
  final xs = <double>[], ys = <double>[];
  // نقطة غامقة: أغمق من الورق بوضوح، وحافة (مو وسط مساحة سودة كبيرة)، وبعيدة عن أطراف الصورة
  // (حافة الطاولة أو إطار الصورة مو كتابة)
  final mx = (w * 0.06).round(), my = (h * 0.06).round();
  for (var y = math.max(1, my); y < h - math.max(1, my); y++) {
    for (var x = math.max(1, mx); x < w - math.max(1, mx); x++) {
      final l = lum[y * w + x];
      if (l > dark) continue;
      if (lum[(y - 1) * w + x] < dark && lum[(y + 1) * w + x] < dark) continue;
      xs.add(x - w / 2);
      ys.add(y - h / 2);
    }
  }
  if (xs.length < 50) return 0;
  // تخفيف العدد للسرعة
  final step = math.max(1, xs.length ~/ 40000);
  final px = <double>[], py = <double>[];
  for (var i = 0; i < xs.length; i += step) {
    px.add(xs[i]);
    py.add(ys[i]);
  }
  final diag = math.sqrt(w * w + h * h).ceil() + 2;
  final bins = Float64List(diag * 2);
  double score(double deg) {
    final a = deg * math.pi / 180, c = math.cos(a), s = math.sin(a);
    bins.fillRange(0, bins.length, 0);
    for (var i = 0; i < px.length; i++) {
      // نفس اتجاه rotateFine: y الجديد للنقطة بعد التدوير
      final yy = px[i] * s + py[i] * c;
      bins[(yy + diag).round()] += 1;
    }
    var t = 0.0;
    for (final v in bins) {
      t += v * v;
    }
    return t;
  }

  var best = 0.0, bestS = score(0);
  for (var i = -(maxDeg * 4).round(); i <= (maxDeg * 4).round(); i++) {
    final d = i / 4;
    final sc = score(d);
    if (sc > bestS) {
      bestS = sc;
      best = d;
    }
  }
  final lo = best - 0.25, hi = best + 0.25;
  for (var d = lo; d <= hi + 1e-9; d += 0.02) {
    final sc = score(d);
    if (sc > bestS) {
      bestS = sc;
      best = d;
    }
  }
  return (best * 20).round() / 20;
}
