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
  const target = 360;
  final scale = target / math.max(src.width, src.height);
  final small = scale < 1
      ? img.copyResize(src, width: (src.width * scale).round(), height: (src.height * scale).round())
      : img.Image.from(src);
  final w = small.width, h = small.height;
  final gray = img.gaussianBlur(img.grayscale(small), radius: 2);
  final lum = Uint8List(w * h);
  for (final p in gray) {
    lum[p.y * w + p.x] = p.r.toInt();
  }
  final t = _otsu(lum);

  Quad? best;
  var bestScore = 0.0;
  for (final bright in [true, false]) {
    final mask = Uint8List(w * h);
    for (var i = 0; i < lum.length; i++) {
      mask[i] = ((lum[i] > t) == bright) ? 1 : 0;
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
    // قد ايش المنطقة تشبه مستطيل (البطاقة لازم تملي الشكل الرباعي)
    final rect = area / qa;
    final touchesBorder = quad.where((p) => p.x < 0.01 || p.x > 0.99 || p.y < 0.01 || p.y > 0.99).length;
    final score = rect * math.sqrt(area) * (touchesBorder >= 3 ? 0.3 : 1);
    if (rect > 0.75 && score > bestScore) {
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

double _quadArea(Quad q) {
  var a = 0.0;
  for (var i = 0; i < 4; i++) {
    final p = q[i], n = q[(i + 1) % 4];
    a += p.x * n.y - n.x * p.y;
  }
  return a.abs() / 2;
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
      return _sharpen(img.normalize(img.Image.from(src), min: 0, max: 255));
    case ScanMode.enhanced:
      return _sharpen(_flatten(src, keepColor: true));
    case ScanMode.gray:
      return _sharpen(_flatten(img.grayscale(img.Image.from(src)), keepColor: false));
    case ScanMode.blackWhite:
      return _adaptiveThreshold(img.grayscale(img.Image.from(src)));
  }
}

/// إزالة الظل: نقسم كل بكسل على "الخلفية" (نسخة مموهة كثير) فتصير الخلفية بيضاء ثابتة.
img.Image _flatten(img.Image src, {required bool keepColor}) {
  final bgSmallW = math.max(8, src.width ~/ 12);
  final bg = img.copyResize(
    img.gaussianBlur(img.copyResize(src, width: bgSmallW), radius: 3),
    width: src.width,
    height: src.height,
    interpolation: img.Interpolation.linear,
  );
  final out = img.Image.from(src);
  for (final p in out) {
    final b = bg.getPixel(p.x, p.y);
    double f(num v, num base) {
      final r = base <= 1 ? 1.0 : (v / base);
      // منحنى تباين: يغمق الكتابة ويبيض الخلفية
      final c = math.pow(r.clamp(0.0, 1.0), 1.6).toDouble();
      return (c * 255).clamp(0, 255).toDouble();
    }

    if (keepColor) {
      p
        ..r = f(p.r, b.r)
        ..g = f(p.g, b.g)
        ..b = f(p.b, b.b);
    } else {
      final v = f(p.r, b.r);
      p
        ..r = v
        ..g = v
        ..b = v;
    }
  }
  return out;
}

img.Image _sharpen(img.Image src) =>
    img.convolution(src, filter: const [0, -1, 0, -1, 5, -1, 0, -1, 0], div: 1, offset: 0);

/// أبيض وأسود مثل السكانر: كل بكسل يتقارن ويه متوسط ما حوله.
img.Image _adaptiveThreshold(img.Image gray) {
  final smallW = math.max(16, gray.width ~/ 8);
  final mean = img.copyResize(
    img.gaussianBlur(img.copyResize(gray, width: smallW), radius: 2),
    width: gray.width,
    height: gray.height,
    interpolation: img.Interpolation.linear,
  );
  final out = img.Image(width: gray.width, height: gray.height);
  for (final p in gray) {
    final m = mean.getPixel(p.x, p.y).r;
    final v = p.r < m * 0.88 ? 0 : 255;
    out.setPixelRgb(p.x, p.y, v, v, v);
  }
  return out;
}

/// مساعد: من بايتات لصورة مع تصحيح اتجاه الكاميرا، وتصغير الصور العملاقة.
img.Image? decodeForScan(Uint8List bytes, {int maxSide = 2600}) {
  final d = img.decodeImage(bytes);
  if (d == null) return null;
  final o = img.bakeOrientation(d);
  if (math.max(o.width, o.height) <= maxSide) return o;
  return o.width >= o.height ? img.copyResize(o, width: maxSide) : img.copyResize(o, height: maxSide);
}
