import 'dart:math' as math;

/// مستطيل بإحداثيات العرض (مثل ما تشوف الصفحة): الأصل بالزاوية العليا اليسرى، بالنقاط.
class DRect {
  const DRect(this.left, this.top, this.right, this.bottom);
  final double left, top, right, bottom;
  double get width => right - left;
  double get height => bottom - top;
  double get cx => (left + right) / 2;
  double get cy => (top + bottom) / 2;
  double get area => math.max(0, width) * math.max(0, height);

  DRect union(DRect o) =>
      DRect(math.min(left, o.left), math.min(top, o.top), math.max(right, o.right), math.max(bottom, o.bottom));

  double overlapArea(DRect o) {
    final w = math.min(right, o.right) - math.max(left, o.left);
    final h = math.min(bottom, o.bottom) - math.max(top, o.top);
    return w <= 0 || h <= 0 ? 0 : w * h;
  }

  bool containsRect(DRect o, [double tol = 0.5]) =>
      o.left >= left - tol && o.right <= right + tol && o.top >= top - tol && o.bottom <= bottom + tol;

  bool containsPoint(double x, double y) => x >= left && x <= right && y >= top && y <= bottom;

  DRect normalized() =>
      DRect(math.min(left, right), math.min(top, bottom), math.max(left, right), math.max(top, bottom));

  @override
  String toString() =>
      'DRect(${left.toStringAsFixed(1)}, ${top.toStringAsFixed(1)}, ${right.toStringAsFixed(1)}, ${bottom.toStringAsFixed(1)})';
}

/// هندسة صفحة PDF: الصندوق الظاهر (L,B,W,H بإحداثيات الصفحة الأصلية، الأصل تحت يسار)
/// والتدوير (0..3 بمضاعفات 90 مع عقارب الساعة).
class PageGeom {
  const PageGeom({required this.left, required this.bottom, required this.width, required this.height, this.rotation = 0});
  final double left, bottom, width, height;
  final int rotation;

  double get top => bottom + height;

  /// مقاس الصفحة مثل ما تنعرض.
  double get displayWidth => rotation.isOdd ? height : width;
  double get displayHeight => rotation.isOdd ? width : height;

  /// نقطة من إحداثيات الصفحة الأصلية ← إحداثيات العرض.
  (double, double) toDisplay(double x, double y) {
    final u0 = (x - left) / width, v0 = (top - y) / height;
    final (u, v) = switch (rotation & 3) {
      1 => (1 - v0, u0),
      2 => (1 - u0, 1 - v0),
      3 => (v0, 1 - u0),
      _ => (u0, v0),
    };
    return (u * displayWidth, v * displayHeight);
  }

  /// نقطة من إحداثيات العرض ← الصفحة الأصلية.
  (double, double) toPage(double dx, double dy) {
    final u = dx / displayWidth, v = dy / displayHeight;
    final (u0, v0) = switch (rotation & 3) {
      1 => (v, 1 - u),
      2 => (1 - u, 1 - v),
      3 => (1 - v, u),
      _ => (u, v),
    };
    return (left + u0 * width, top - v0 * height);
  }

  /// مستطيل من الصفحة الأصلية (يسار، تحت، يمين، فوق) ← مستطيل عرض.
  DRect rectToDisplay(double l, double b, double r, double t) {
    final (x1, y1) = toDisplay(l, b);
    final (x2, y2) = toDisplay(r, t);
    return DRect(x1, y1, x2, y2).normalized();
  }

  /// مصفوفة PDF [a b c d e f] تنقل طبقة مرسومة بإحداثيات العرض (PDF: الأصل تحت يسار،
  /// بمقاس العرض) إلى مكانها الصحيح بالصفحة الأصلية.
  List<double> overlayMatrix() => switch (rotation & 3) {
        1 => [0, 1, -1, 0, left + width, bottom],
        2 => [-1, 0, 0, -1, left + width, bottom + height],
        3 => [0, -1, 1, 0, left, top],
        _ => [1, 0, 0, 1, left, bottom],
      };
}

/// تركيب مصفوفتين PDF: تطبيق [a] أولاً ثم [b].
List<double> mulMatrix(List<double> a, List<double> b) => [
      a[0] * b[0] + a[1] * b[2],
      a[0] * b[1] + a[1] * b[3],
      a[2] * b[0] + a[3] * b[2],
      a[2] * b[1] + a[3] * b[3],
      a[4] * b[0] + a[5] * b[2] + b[4],
      a[4] * b[1] + a[5] * b[3] + b[5],
    ];

/// معكوس مصفوفة PDF.
List<double> invertMatrix(List<double> m) {
  final det = m[0] * m[3] - m[1] * m[2];
  if (det == 0) throw ArgumentError('مصفوفة غير قابلة للعكس');
  final a = m[3] / det, b = -m[1] / det, c = -m[2] / det, d = m[0] / det;
  return [a, b, c, d, -(m[4] * a + m[5] * c), -(m[4] * b + m[5] * d)];
}

/// مصفوفة تضع صفحة [g] (بمحتواها بإحداثيات الصفحة الأصلية) على ورقة [paperW]×[paperH]:
/// تُدار كما تُعرض، وتُصغَّر أو تُكبَّر لتملأ المساحة داخل [margin] مع حفظ النسبة، وبالوسط.
List<double> fitPageMatrix(PageGeom g, double paperW, double paperH, double margin) {
  final dw = g.displayWidth, dh = g.displayHeight;
  final aw = math.max(1.0, paperW - 2 * margin), ah = math.max(1.0, paperH - 2 * margin);
  final s = math.min(aw / dw, ah / dh);
  return mulMatrix(invertMatrix(g.overlayMatrix()), [s, 0, 0, s, (paperW - dw * s) / 2, (paperH - dh * s) / 2]);
}
