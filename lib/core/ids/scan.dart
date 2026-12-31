import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// نقطة بنسبة من حجم الصورة (0..1).
class NPoint {
  const NPoint(this.x, this.y);
  final double x, y;
  @override
  String toString() => 'NPoint(${x.toStringAsFixed(3)}, ${y.toStringAsFixed(3)})';
}

/// الزوايا: أعلى يسار، أعلى يمين، أسفل يمين، أسفل يسار.
typedef Quad = List<NPoint>;

const Quad fullQuad = [NPoint(0.03, 0.03), NPoint(0.97, 0.03), NPoint(0.97, 0.97), NPoint(0.03, 0.97)];

/// يكتشف حواف الورقة/البطاقة تلقائياً.
/// الطريقة: تصغير → رمادي → تنعيم → عتبة أوتسو → أكبر منطقة متصلة (فاتحة أو غامقة)
/// → زواياها الأربعة. يرجع null إذا ما لگه شي واضح.
Quad? detectDocument(img.Image src) {
  if (src.width < 16 || src.height < 16) return null;
  const target = 360;
  final scale = target / math.max(src.width, src.height);
  final small = scale < 1
      ? img.copyResize(src, width: (src.width * scale).round(), height: (src.height * scale).round())
      : img.Image.from(src);
  final w = small.width, h = small.height;
  final gray = img.gaussianBlur(img.grayscale(img.Image.from(small)), radius: 2);
  final lum = Uint8List(w * h);
  for (final p in gray) {
    lum[p.y * w + p.x] = p.r.toInt();
  }
  final t = _otsu(lum);

  // لون الخلفية (الميز أو الأرضية) من أطراف الصورة: كلشي يختلف عنه = البطاقة،
  // حتى لو بيها أجزاء ملونة أو غامقة (مثل شريط أزرق فوك البطاقة).
  final col = img.gaussianBlur(img.Image.from(small), radius: 2);
  final rs = <int>[], gs = <int>[], bs = <int>[];
  void edge(int x, int y) {
    final p = col.getPixel(x, y);
    rs.add(p.r.toInt());
    gs.add(p.g.toInt());
    bs.add(p.b.toInt());
  }

  for (var x = 0; x < w; x++) {
    edge(x, 0);
    edge(x, h - 1);
  }
  for (var y = 0; y < h; y++) {
    edge(0, y);
    edge(w - 1, y);
  }
  int med(List<int> v) => (List<int>.of(v)..sort())[v.length ~/ 2];
  final bg = (med(rs), med(gs), med(bs));
  final edgeDist = [for (var i = 0; i < rs.length; i++) (rs[i] - bg.$1).abs() + (gs[i] - bg.$2).abs() + (bs[i] - bg.$3).abs()]
    ..sort();
  final tol = math.max(40, (edgeDist[(edgeDist.length * 0.95).floor().clamp(0, edgeDist.length - 1)] * 1.5).round());
  final notBg = Uint8List(w * h);
  for (final p in col) {
    final d = (p.r.toInt() - bg.$1).abs() + (p.g.toInt() - bg.$2).abs() + (p.b.toInt() - bg.$3).abs();
    notBg[p.y * w + p.x] = d > tol ? 1 : 0;
  }

  Quad? best;
  var bestScore = 0.0;
  for (final mode in [0, 1, 2]) {
    final mask = Uint8List(w * h);
    if (mode == 2) {
      mask.setAll(0, notBg);
    } else {
      final bright = mode == 0;
      for (var i = 0; i < lum.length; i++) {
        mask[i] = ((lum[i] > t) == bright) ? 1 : 0;
      }
    }
    final comp = _largestComponent(mask, w, h);
    if (comp == null) continue;
    final area = comp.length / (w * h);
    if (area < 0.08 || area > 0.97) continue;
    // الزوايا: أقصى نقاط باتجاه القطرين
    var tl = comp.first, tr = comp.first, br = comp.first, bl = comp.first;
    for (final i in comp) {
      final x = i % w, y = i ~/ w;
      if (x + y < (tl % w) + (tl ~/ w)) tl = i;
      if (x + y > (br % w) + (br ~/ w)) br = i;
      if (x - y > (tr % w) - (tr ~/ w)) tr = i;
      if (x - y < (bl % w) - (bl ~/ w)) bl = i;
    }
    final quad = [for (final i in [tl, tr, br, bl]) NPoint((i % w + 0.5) / w, (i ~/ w + 0.5) / h)];
    final qa = _quadArea(quad);
    if (qa <= 0) continue;
    // الورقة تملأ الشكل الرباعي ولا تخرج عنه؛ والأشياء في الصور العادية (وجه، كوب) حوافها منحنية فتخرج
    var inside = 0;
    for (final i in comp) {
      final x = (i % w + 0.5) / w, y = (i ~/ w + 0.5) / h;
      if (_inQuad(quad, x, y, 1.6 / math.min(w, h))) inside++;
    }
    if (inside < comp.length * 0.96) continue;
    final rect = inside / (w * h) / qa;
    final touchesBorder = quad.where((p) => p.x < 0.01 || p.x > 0.99 || p.y < 0.01 || p.y > 0.99).length;
    final score = rect * math.sqrt(area) * (touchesBorder >= 3 ? 0.3 : 1);
    if (rect > 0.78 && score > bestScore) {
      bestScore = score;
      best = quad;
    }
  }
  return best;
}

int _otsu(Uint8List lum) {
  final hist = List<int>.filled(256, 0);
  for (final v in lum) {
    hist[v]++;
  }
  final total = lum.length;
  var sum = 0.0;
  for (var i = 0; i < 256; i++) {
    sum += i * hist[i];
  }
  var sumB = 0.0, wB = 0, maxVar = 0.0, threshold = 127;
  for (var i = 0; i < 256; i++) {
    wB += hist[i];
    if (wB == 0) continue;
    final wF = total - wB;
    if (wF == 0) break;
    sumB += i * hist[i];
    final mB = sumB / wB, mF = (sum - sumB) / wF;
    final v = wB * wF * (mB - mF) * (mB - mF);
    if (v > maxVar) {
      maxVar = v;
      threshold = i;
    }
  }
  return threshold;
}

List<int>? _largestComponent(Uint8List mask, int w, int h) {
  final seen = Uint8List(w * h);
  List<int>? best;
  final stack = <int>[];
  for (var s = 0; s < mask.length; s++) {
    if (mask[s] == 0 || seen[s] == 1) continue;
    final comp = <int>[];
    stack
      ..clear()
      ..add(s);
    seen[s] = 1;
    while (stack.isNotEmpty) {
      final i = stack.removeLast();
      comp.add(i);
      final x = i % w, y = i ~/ w;
      void push(int j) {
        if (mask[j] == 1 && seen[j] == 0) {
          seen[j] = 1;
          stack.add(j);
        }
      }

      if (x > 0) push(i - 1);
      if (x < w - 1) push(i + 1);
      if (y > 0) push(i - w);
      if (y < h - 1) push(i + w);
    }
    if (best == null || comp.length > best.length) best = comp;
  }
  return best;
}

/// داخل الشكل الرباعي (بترتيب عقارب الساعة) مع سماح [tol] عند الحافة.
bool _inQuad(Quad q, double x, double y, double tol) {
  for (var i = 0; i < 4; i++) {
    final a = q[i], b = q[(i + 1) % 4], dx = b.x - a.x, dy = b.y - a.y, len = math.sqrt(dx * dx + dy * dy);
    if (len > 0 && (dx * (y - a.y) - dy * (x - a.x)) / len < -tol) return false;
  }
  return true;
}

double _quadArea(Quad q) {
  var a = 0.0;
  for (var i = 0; i < 4; i++) {
    final p = q[i], n = q[(i + 1) % 4];
    a += p.x * n.y - n.x * p.y;
  }
  return a.abs() / 2;
}

/// يرتب الزوايا: أعلى يسار، أعلى يمين، أسفل يمين، أسفل يسار، حتى لو المستخدم سحب زاوية
/// لمكان زاوية ثانية (بدون ترتيب الصورة تطلع مقلوبة أو ملفوفة).
Quad orderQuad(Quad q) {
  final cx = q.fold(0.0, (a, p) => a + p.x) / 4, cy = q.fold(0.0, (a, p) => a + p.y) / 4;
  final s = [...q]..sort((a, b) => math.atan2(a.y - cy, a.x - cx).compareTo(math.atan2(b.y - cy, b.x - cx)));
  // بعد الترتيب بالزاوية: نبدي من الأقرب لأعلى اليسار
  var start = 0;
  for (var i = 1; i < 4; i++) {
    if (s[i].x + s[i].y < s[start].x + s[start].y) start = i;
  }
  return [for (var i = 0; i < 4; i++) s[(start + i) % 4]];
}

/// يقص ويعدل الميلان حسب الزوايا، ويطلع صورة بالحجم المطلوب.
img.Image rectify(img.Image src, Quad q, int outW, int outH) {
  img.Point pt(NPoint p) => img.Point(p.x * (src.width - 1), p.y * (src.height - 1));
  final out = img.Image(width: outW, height: outH, numChannels: src.numChannels);
  return img.copyRectify(
    src,
    topLeft: pt(q[0]),
    topRight: pt(q[1]),
    bottomRight: pt(q[2]),
    bottomLeft: pt(q[3]),
    interpolation: img.Interpolation.linear,
    toImage: out,
  );
}

/// العرض/الارتفاع الطبيعي للمنطقة المختارة (حتى ما تنمط الورقة إذا ما اخترت قالب).
(int, int) naturalSize(img.Image src, Quad q) {
  double d(NPoint a, NPoint b) =>
      math.sqrt(math.pow((a.x - b.x) * src.width, 2) + math.pow((a.y - b.y) * src.height, 2));
  final w = math.max(d(q[0], q[1]), d(q[3], q[2]));
  final h = math.max(d(q[0], q[3]), d(q[1], q[2]));
  return (math.max(1, w.round()), math.max(1, h.round()));
}

enum ScanMode {
  original('أصلي'),
  enhanced('محسّن'),
  gray('رمادي'),
  blackWhite('أبيض وأسود');

  const ScanMode(this.label);
  final String label;
}

/// يحسّن وضوح المسح: إزالة الظل والإضاءة الغير متساوية، تبييض الخلفية، وتغميق الكتابة، وحدّة.
img.Image enhance(img.Image src, ScanMode mode) {
  switch (mode) {
    case ScanMode.original:
      // أصلي = نفس الصورة بالضبط (بس القص وتعديل الميلان)
      return src;
    case ScanMode.enhanced:
      return _evenLight(src, gray: false);
    case ScanMode.gray:
      return _evenLight(src, gray: true);
    case ScanMode.blackWhite:
      return _blackWhite(src);
  }
}

double _lum(num r, num g, num b) => 0.299 * r + 0.587 * g + 0.114 * b;

/// خريطة إضاءة الورقة: نصغر الصورة، ناخذ أفتح قيمة بكل منطقة (الورقة أفتح من الكتابة)،
/// ونمّوهها. هيچ الظل ينحسب بدون ما الكتابة أو المربعات الملونة تأثر عليه (بدون هالات).
({Float32List map, int w, int h, double median}) _illumination(img.Image src) {
  final sw = math.max(24, src.width ~/ 24);
  final sh = math.max(24, (src.height * sw / src.width).round());
  final small = img.copyResize(src, width: sw, height: sh, interpolation: img.Interpolation.average);
  var l = Float32List(sw * sh);
  for (final p in small) {
    l[p.y * sw + p.x] = _lum(p.r, p.g, p.b);
  }
  // الوسيط من الصورة نفسها (قبل أخذ الأفتح) حتى نعرف هي ورقة فاتحة لو شاشة داكنة
  final median = _median(l);
  // أعلى قيمة بجيرة 3×3، ثلاث مرات
  for (var it = 0; it < 3; it++) {
    final o = Float32List(sw * sh);
    for (var y = 0; y < sh; y++) {
      for (var x = 0; x < sw; x++) {
        var m = 0.0;
        for (var dy = -1; dy <= 1; dy++) {
          final yy = (y + dy).clamp(0, sh - 1);
          for (var dx = -1; dx <= 1; dx++) {
            final v = l[yy * sw + (x + dx).clamp(0, sw - 1)];
            if (v > m) m = v;
          }
        }
        o[y * sw + x] = m;
      }
    }
    l = o;
  }
  // تمويه خفيف (صندوق 5×5 مرتين ≈ غاوسي)
  for (var it = 0; it < 2; it++) {
    final o = Float32List(sw * sh);
    for (var y = 0; y < sh; y++) {
      for (var x = 0; x < sw; x++) {
        var sum = 0.0;
        for (var dy = -2; dy <= 2; dy++) {
          final yy = (y + dy).clamp(0, sh - 1);
          for (var dx = -2; dx <= 2; dx++) {
            sum += l[yy * sw + (x + dx).clamp(0, sw - 1)];
          }
        }
        o[y * sw + x] = sum / 25;
      }
    }
    l = o;
  }
  return (map: l, w: sw, h: sh, median: median);
}

/// قيمة الإضاءة بأي بكسل (استيفاء خطي من الخريطة الصغيرة).
double _sampleIllum(({Float32List map, int w, int h, double median}) il, int x, int y, int W, int H) {
  final fx = (x + 0.5) * il.w / W - 0.5, fy = (y + 0.5) * il.h / H - 0.5;
  final x0 = fx.floor().clamp(0, il.w - 1), y0 = fy.floor().clamp(0, il.h - 1);
  final x1 = (x0 + 1).clamp(0, il.w - 1), y1 = (y0 + 1).clamp(0, il.h - 1);
  final ax = (fx - x0).clamp(0.0, 1.0), ay = (fy - y0).clamp(0.0, 1.0);
  final m = il.map, w = il.w;
  final top = m[y0 * w + x0] * (1 - ax) + m[y0 * w + x1] * ax;
  final bot = m[y1 * w + x0] * (1 - ax) + m[y1 * w + x1] * ax;
  return top * (1 - ay) + bot * ay;
}

double _median(Float32List v) {
  final c = Float32List.fromList(v)..sort();
  return c.isEmpty ? 255 : c[c.length ~/ 2];
}

/// صورة غامقة (شاشة بالوضع الداكن، ليل...): ما نشيل ظل، بس نمد التباين.
img.Image _stretch(img.Image src, {required bool gray}) {
  final hist = List<int>.filled(256, 0);
  for (final p in src) {
    hist[_lum(p.r, p.g, p.b).round().clamp(0, 255)]++;
  }
  final total = src.width * src.height;
  int pct(double q) {
    var acc = 0;
    for (var i = 0; i < 256; i++) {
      acc += hist[i];
      if (acc >= total * q) return i;
    }
    return 255;
  }

  final lo = pct(0.005), hi = pct(0.995);
  final span = math.max(10, hi - lo);
  final out = img.Image.from(src);
  for (final p in out) {
    double f(num v) => ((v - lo) * 255 / span).clamp(0, 255).toDouble();
    if (gray) {
      final v = f(_lum(p.r, p.g, p.b));
      p
        ..r = v
        ..g = v
        ..b = v;
    } else {
      p
        ..r = f(p.r)
        ..g = f(p.g)
        ..b = f(p.b);
    }
  }
  return out;
}

/// يوحّد الإضاءة (يشيل الظل)، والخلفية الفاتحة تصير بيضاء، والكتابة تغمق شوية.
/// الألوان تبقى (التصحيح على الإضاءة بس)، فالأختام والصور الملونة ما تتخرب.
img.Image _evenLight(img.Image src, {required bool gray}) {
  final il = _illumination(src);
  if (il.median < 110) return _stretch(src, gray: gray);
  final W = src.width, H = src.height;
  final out = img.Image.from(src);
  for (final p in out) {
    final g = (255 / math.max(1, _sampleIllum(il, p.x, p.y, W, H))).clamp(1.0, 3.0);
    double f(num v) {
      final x = (v * g / 255).clamp(0.0, 1.0);
      return (x > 0.92 ? 1.0 : math.pow(x / 0.92, 1.15).toDouble()) * 255;
    }

    if (gray) {
      final v = f(_lum(p.r, p.g, p.b));
      p
        ..r = v
        ..g = v
        ..b = v;
    } else {
      p
        ..r = f(p.r)
        ..g = f(p.g)
        ..b = f(p.b);
    }
  }
  return out;
}

/// أبيض وأسود مثل السكانر: بعد توحيد الإضاءة، كل شي أغمق من الحد يصير أسود.
/// الصور الغامقة (كتابة فاتحة على خلفية غامقة) تنقلب حتى تطلع كتابة سودة على أبيض.
img.Image _blackWhite(img.Image src) {
  final il = _illumination(src);
  final dark = il.median < 110;
  final even = dark ? _stretch(src, gray: true) : _evenLight(src, gray: true);
  final out = img.Image(width: src.width, height: src.height);
  for (final p in even) {
    var v = p.r.toDouble();
    if (dark) v = 255 - v;
    final b = v < 150 ? 0 : 255;
    out.setPixelRgb(p.x, p.y, b, b, b);
  }
  return out;
}

/// مساعد: من بايتات لصورة مع تصحيح اتجاه الكاميرا، وتصغير الصور العملاقة.
img.Image? decodeForScan(Uint8List bytes, {int maxSide = 2600}) {
  img.Image? d;
  try {
    d = img.decodeImage(bytes);
  } catch (_) {
    return null;
  }
  if (d == null) return null;
  var o = img.bakeOrientation(d);
  // صور بلوحة ألوان (PNG8/GIF) أو 16 بت أو رمادية: نحولها RGB عادي حتى القص والتحسين يطلعون صح
  if (o.hasPalette || o.format != img.Format.uint8 || o.numChannels < 3) {
    o = o.convert(format: img.Format.uint8, numChannels: o.hasAlpha ? 4 : 3);
  }
  if (math.max(o.width, o.height) <= maxSide) return o;
  return o.width >= o.height ? img.copyResize(o, width: maxSide) : img.copyResize(o, height: maxSide);
}
