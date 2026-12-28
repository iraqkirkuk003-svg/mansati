import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/ids/scan.dart';
import 'package:nexa/features/ids/scan_editor.dart';

/// القص بتعديل الصور: مستطيل يدوي (زوايا وحواف) يبقى مستطيل وداخل الصورة.
void main() {
  List<double> box(Quad q) => [q[0].x, q[0].y, q[2].x, q[2].y];
  void near(List<double> a, List<double> b) {
    for (var i = 0; i < 4; i++) {
      expect(a[i], closeTo(b[i], 1e-9), reason: '$a ≠ $b');
    }
  }

  test('سحب زاوية المستطيل: المقابلة ثابتة، ويبقى مستطيل مرتب حتى لو عبرت', () {
    final q = rectQuad(0.2, 0.2, 0.5, 0.4);
    final a = dragRectCorner(q, 2, const NPoint(0.9, 0.8));
    near(box(a), [0.2, 0.2, 0.9, 0.8]);
    expect(a[1].x, closeTo(0.9, 1e-9));
    expect(a[3].y, closeTo(0.8, 1e-9));
    // الزاوية عبرت المقابلة: الترتيب يبقى (فوق يسار أول)
    final b = dragRectCorner(q, 2, const NPoint(0.1, 0.1));
    near(box(b), [0.1, 0.1, 0.2, 0.2]);
    // برّه الصورة: ينحصر
    final c = dragRectCorner(q, 0, const NPoint(-0.5, -0.3));
    near(box(c), [0.0, 0.0, 0.7, 0.6]);
    // أصغر حد
    final d = dragRectCorner(q, 2, const NPoint(0.2, 0.2));
    expect(d[2].x - d[0].x, greaterThanOrEqualTo(0.04 - 1e-9));
  });

  test('سحب حافة المستطيل: بس هي تتحرك، وما تعبر المقابلة ولا تطلع برّه', () {
    final q = rectQuad(0.2, 0.2, 0.5, 0.4);
    near(box(dragRectEdge(q, 0, 0, -0.1)), [0.2, 0.1, 0.7, 0.6]);
    near(box(dragRectEdge(q, 1, 0.5, 0)), [0.2, 0.2, 1.0, 0.6]);
    expect(box(dragRectEdge(q, 2, 0, -0.9))[3], closeTo(0.24, 1e-9));
    expect(box(dragRectEdge(q, 3, -0.9, 0))[0], closeTo(0.0, 1e-9));
  });
}
