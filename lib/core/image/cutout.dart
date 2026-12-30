import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'image_tools.dart' show decodeUpright;

/// عزل الشخص أو الشيء عن الخلفية: الجزء الحسابي (تجهيز مدخل النموذج، تنعيم الحافة على تفاصيل الصورة، والتركيب).
/// تشغيل النموذج نفسه في cutout_model.dart. كل الدوال تعمل بخيط منفصل.

/// ضلع مدخل النموذج (u2netp).
const cutoutSide = 320;

/// قناع: 0 خلفية، 255 يبقى. أبعاده أصغر من الصورة عادةً ويُكبَّر عند التركيب.
class CutMask {
  CutMask(this.width, this.height, this.data);
  final int width, height;
  final Uint8List data;

  /// نسبة ما يبقى من الصورة (0..1).
  double get share => data.isEmpty ? 0 : data.fold<int>(0, (a, b) => a + b) / (255 * data.length);
  CutMask copy() => CutMask(width, height, Uint8List.fromList(data));
}

/// الصورة ← مصفوفة النموذج (1×3×320×320) بنفس تطبيع التدريب.
Float32List cutoutInput(Uint8List bytes) {
  final im = img.copyResize(decodeUpright(bytes).convert(numChannels: 3), width: cutoutSide, height: cutoutSide, interpolation: img.Interpolation.average);
  final px = im.getBytes(order: img.ChannelOrder.rgb);
  var top = 1;
  for (final v in px) {
    if (v > top) top = v;
  }
  const mean = [0.485, 0.456, 0.406], std = [0.229, 0.224, 0.225];
  const n = cutoutSide * cutoutSide;
  final out = Float32List(3 * n);
  for (var i = 0; i < n; i++) {
    for (var c = 0; c < 3; c++) {
      out[c * n + i] = (px[i * 3 + c] / top - mean[c]) / std[c];
    }
  }
  return out;
}

/// نتيجة النموذج (320×320) ← قناع حافته على حافة الشيء في الصورة نفسها (مرشّح موجَّه بإضاءة الصورة).
CutMask cutoutMask(({Uint8List bytes, List<double> out}) a) {
  if (a.out.length != cutoutSide * cutoutSide) throw const FormatException('نتيجة النموذج غير متوقعة');
  var lo = double.infinity, hi = -double.infinity;
  for (final v in a.out) {
    if (v < lo) lo = v;
    if (v > hi) hi = v;
  }
  final span = hi - lo < 1e-6 ? 1.0 : hi - lo;
  final src = decodeUpright(a.bytes);
  final k = math.min(1.0, 1600 / math.max(src.width, src.height));
  final w = math.max(1, (src.width * k).round()), h = math.max(1, (src.height * k).round());
  final small = (k < 1 ? img.copyResize(src, width: w, height: h, interpolation: img.Interpolation.average) : src).convert(numChannels: 3);
  final rgb = small.getBytes(order: img.ChannelOrder.rgb);
  final guide = Float64List(w * h), p = Float64List(w * h);
  for (var i = 0; i < w * h; i++) {
    guide[i] = (rgb[i * 3] * 0.299 + rgb[i * 3 + 1] * 0.587 + rgb[i * 3 + 2] * 0.114) / 255;
  }
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      p[y * w + x] = (_sample(a.out, cutoutSide, cutoutSide, (x + 0.5) / w * cutoutSide - 0.5, (y + 0.5) / h * cutoutSide - 0.5) - lo) / span;
    }
  }
  final q = _guided(guide, p, w, h, math.max(2, (math.max(w, h) / 160).round()), 1e-4);
  final m = Uint8List(w * h);
  for (var i = 0; i < m.length; i++) {
    m[i] = (((q[i] - 0.18) / 0.68).clamp(0.0, 1.0) * 255).round();
  }
  return CutMask(w, h, m);
}

double _sample(List<double> a, int w, int h, double x, double y) {
  final x0 = x.floor(), y0 = y.floor();
  final fx = x - x0, fy = y - y0;
  double at(int xx, int yy) => a[yy.clamp(0, h - 1) * w + xx.clamp(0, w - 1)];
  return (at(x0, y0) * (1 - fx) + at(x0 + 1, y0) * fx) * (1 - fy) + (at(x0, y0 + 1) * (1 - fx) + at(x0 + 1, y0 + 1) * fx) * fy;
}

/// متوسط مربع نصف قطره [r] (نافذة متحركة: سرعته لا تعتمد على حجمها).
Float64List _box(Float64List a, int w, int h, int r) {
  final t = Float64List(a.length), o = Float64List(a.length);
  final n = 2 * r + 1;
  for (var y = 0; y < h; y++) {
    final row = y * w;
    var s = a[row] * (r + 1);
    for (var x = 1; x <= r; x++) {
      s += a[row + math.min(x, w - 1)];
    }
    for (var x = 0; x < w; x++) {
      t[row + x] = s / n;
      s += a[row + math.min(x + r + 1, w - 1)] - a[row + math.max(x - r, 0)];
    }
  }
  for (var x = 0; x < w; x++) {
    var s = t[x] * (r + 1);
    for (var y = 1; y <= r; y++) {
      s += t[math.min(y, h - 1) * w + x];
    }
    for (var y = 0; y < h; y++) {
      o[y * w + x] = s / n;
      s += t[math.min(y + r + 1, h - 1) * w + x] - t[math.max(y - r, 0) * w + x];
    }
  }
  return o;
}

Float64List _guided(Float64List g, Float64List p, int w, int h, int r, double eps) {
  final n = g.length;
  final gp = Float64List(n), gg = Float64List(n);
  for (var i = 0; i < n; i++) {
    gp[i] = g[i] * p[i];
    gg[i] = g[i] * g[i];
  }
  final mg = _box(g, w, h, r), mp = _box(p, w, h, r), mgp = _box(gp, w, h, r), mgg = _box(gg, w, h, r);
  for (var i = 0; i < n; i++) {
    final a = (mgp[i] - mg[i] * mp[i]) / (mgg[i] - mg[i] * mg[i] + eps);
    gp[i] = a;
    gg[i] = mp[i] - a * mg[i];
  }
  final ma = _box(gp, w, h, r), mb = _box(gg, w, h, r);
  for (var i = 0; i < n; i++) {
    ma[i] = ma[i] * g[i] + mb[i];
  }
  return ma;
}

/// فرشاة التصحيح: ترسم على القناع نفسه. الإحداثيات نسبية (0..1) ونصف القطر نسبة من العرض.
void paintMask(CutMask m, List<(double, double)> points, double radius, {required bool keep}) {
  if (points.isEmpty) return;
  final r = math.max(1.0, radius * m.width), v = keep ? 255 : 0;
  void dab(double cx, double cy) {
    final x0 = math.max(0, (cx - r - 1).floor()), x1 = math.min(m.width - 1, (cx + r + 1).ceil());
    final y0 = math.max(0, (cy - r - 1).floor()), y1 = math.min(m.height - 1, (cy + r + 1).ceil());
    for (var y = y0; y <= y1; y++) {
      for (var x = x0; x <= x1; x++) {
        final d = math.sqrt((x - cx) * (x - cx) + (y - cy) * (y - cy));
        final f = (r - d + 0.5).clamp(0.0, 1.0); // حافة ناعمة بعرض بكسل
        if (f == 0) continue;
        final i = y * m.width + x;
        m.data[i] = (m.data[i] + (v - m.data[i]) * f).round();
      }
    }
  }

  var (px, py) = (points.first.$1 * m.width, points.first.$2 * m.height);
  dab(px, py);
  for (final p in points.skip(1)) {
    final x = p.$1 * m.width, y = p.$2 * m.height;
    final d = math.sqrt((x - px) * (x - px) + (y - py) * (y - py));
    final steps = math.max(1, (d / (r / 3)).ceil());
    for (var i = 1; i <= steps; i++) {
      dab(px + (x - px) * i / steps, py + (y - py) * i / steps);
    }
    (px, py) = (x, y);
  }
}

/// يركّب النتيجة بدقة الصورة الأصلية كاملة. [replace] لون جديد (RRGGBB رقماً) أو null لخلفية شفافة (PNG).
Uint8List composeCutout(({Uint8List bytes, CutMask mask, int? replace, int maxSide}) a) {
  var src = decodeUpright(a.bytes);
  if (a.maxSide > 0 && math.max(src.width, src.height) > a.maxSide) {
    src = src.width >= src.height ? img.copyResize(src, width: a.maxSide, interpolation: img.Interpolation.average) : img.copyResize(src, height: a.maxSide, interpolation: img.Interpolation.average);
  }
  final w = src.width, h = src.height, m = a.mask;
  final px = src.convert(numChannels: 4).getBytes(order: img.ChannelOrder.rgba);
  final alpha = Uint8List(w * h);
  final same = m.width == w && m.height == h;
  final data = same ? m.data : null;
  for (var y = 0; y < h; y++) {
    final fy = (y + 0.5) / h * m.height - 0.5;
    final y0 = fy.floor().clamp(0, m.height - 1), y1 = math.min(y0 + 1, m.height - 1);
    final ty = (fy - y0).clamp(0.0, 1.0);
    for (var x = 0; x < w; x++) {
      final i = y * w + x;
      if (data != null) {
        alpha[i] = data[i];
        continue;
      }
      final fx = (x + 0.5) / w * m.width - 0.5;
      final x0 = fx.floor().clamp(0, m.width - 1), x1 = math.min(x0 + 1, m.width - 1);
      final tx = (fx - x0).clamp(0.0, 1.0);
      final t = m.data[y0 * m.width + x0] * (1 - tx) + m.data[y0 * m.width + x1] * tx;
      final b = m.data[y1 * m.width + x0] * (1 - tx) + m.data[y1 * m.width + x1] * tx;
      alpha[i] = (t * (1 - ty) + b * ty).round();
    }
  }
  _cleanEdge(px, alpha, w, h);
  final rep = a.replace;
  if (rep == null) {
    for (var i = 0; i < w * h; i++) {
      px[i * 4 + 3] = (px[i * 4 + 3] * alpha[i] / 255).round();
    }
    return img.encodePng(img.Image.fromBytes(width: w, height: h, bytes: px.buffer, numChannels: 4));
  }
  final r = (rep >> 16) & 0xFF, g = (rep >> 8) & 0xFF, b = rep & 0xFF;
  final out = Uint8List(w * h * 3);
  for (var i = 0; i < w * h; i++) {
    final f = px[i * 4 + 3] / 255 * alpha[i] / 255;
    out[i * 3] = (px[i * 4] * f + r * (1 - f)).round();
    out[i * 3 + 1] = (px[i * 4 + 1] * f + g * (1 - f)).round();
    out[i * 3 + 2] = (px[i * 4 + 2] * f + b * (1 - f)).round();
  }
  return img.encodeJpg(img.Image.fromBytes(width: w, height: h, bytes: out.buffer, numChannels: 3), quality: 95);
}

/// بكسلات الحافة نصف الشفافة فيها من لون الخلفية القديمة (هالة): لونها يُؤخذ من أقرب ما يبقى داخل الشيء.
void _cleanEdge(Uint8List px, Uint8List alpha, int w, int h) {
  final r = math.max(2, (math.max(w, h) / 400).round());
  final from = Uint8List.fromList(px);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final i = y * w + x, a = alpha[i];
      if (a < 6 || a > 235) continue;
      var sr = 0.0, sg = 0.0, sb = 0.0, s = 0.0;
      for (var dy = -r; dy <= r; dy++) {
        final yy = y + dy;
        if (yy < 0 || yy >= h) continue;
        for (var dx = -r; dx <= r; dx++) {
          final xx = x + dx;
          if (xx < 0 || xx >= w) continue;
          final j = yy * w + xx;
          if (alpha[j] < 236) continue;
          final f = 1 / (1 + dx * dx + dy * dy);
          sr += from[j * 4] * f;
          sg += from[j * 4 + 1] * f;
          sb += from[j * 4 + 2] * f;
          s += f;
        }
      }
      if (s == 0) continue;
      final t = 1 - a / 255; // كلما زادت الشفافية زاد أثر الخلفية القديمة
      px[i * 4] = (from[i * 4] * (1 - t) + sr / s * t).round();
      px[i * 4 + 1] = (from[i * 4 + 1] * (1 - t) + sg / s * t).round();
      px[i * 4 + 2] = (from[i * 4 + 2] * (1 - t) + sb / s * t).round();
    }
  }
}
