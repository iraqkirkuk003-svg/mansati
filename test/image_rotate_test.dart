import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:nexa/core/edit/rotate.dart';
import 'package:nexa/features/image_edit/rotate_editor.dart';

/// صفحة وهمية: ورق فاتح وأسطر «كتابة» (مستطيلات صغيرة) أفقية.
img.Image page({int w = 900, int h = 640}) {
  final im = img.Image(width: w, height: h);
  img.fill(im, color: img.ColorRgb8(236, 233, 226));
  for (var y = 80; y < h - 80; y += 34) {
    for (var x = 90; x < w - 90; x += 26) {
      img.fillRect(im, x1: x, y1: y, x2: x + 16 + (x * 7 + y) % 8, y2: y + 9, color: img.ColorRgb8(30, 30, 40));
    }
  }
  return im;
}

void main() {
  test('صفر درجة: نفس الصورة بالضبط', () {
    final p = page();
    final r = rotateFine(p, 0);
    expect([r.width, r.height], [p.width, p.height]);
    expect(r.getPixel(100, 85).r, p.getPixel(100, 85).r);
  });

  test('الاتجاه مثل المعاينة: الموجب مع عقارب الساعة (نقطة يمين المركز تنزل جوّه)', () {
    final im = img.Image(width: 201, height: 201);
    img.fill(im, color: img.ColorRgb8(255, 255, 255));
    img.fillRect(im, x1: 160, y1: 98, x2: 166, y2: 104, color: img.ColorRgb8(0, 0, 0));
    final r = rotateFine(im, 90, bg: img.ColorRgb8(255, 255, 255));
    // بعد 90 مع العقارب: النقطة تصير تحت المركز
    expect(r.getPixel(r.width ~/ 2, r.height ~/ 2 + 62).r, lessThan(60));
    expect(r.getPixel(r.width ~/ 2 + 62, r.height ~/ 2).r, greaterThan(200));
  });

  test('بدون قص: الصورة كلها تبقى والزوايا بلون الورق؛ ويه القص: ماكو زاوية فارغة ونفس النسبة', () {
    final p = page();
    final r = rotateFine(p, 10);
    expect(r.width, greaterThan(p.width));
    expect(r.height, greaterThan(p.height));
    final corner = r.getPixel(0, 0);
    expect((corner.r - 236).abs() <= 3 && (corner.g - 233).abs() <= 3, isTrue, reason: 'لون الورق');
    final blue = img.Image(width: 400, height: 300);
    img.fill(blue, color: img.ColorRgb8(0, 0, 255));
    final c = rotateFine(blue, 8, crop: true, bg: img.ColorRgb8(255, 0, 0));
    for (final (x, y) in [(0, 0), (c.width - 1, 0), (0, c.height - 1), (c.width - 1, c.height - 1)]) {
      expect(c.getPixel(x, y).r, lessThan(40), reason: 'زاوية ($x,$y) مو فارغة');
    }
    expect((c.width / c.height - 400 / 300).abs(), lessThan(0.02));
    final (cw, ch) = innerCropSize(400, 300, 0);
    expect([cw, ch], [400, 300]);
  });

  test('تدوير 90 مضبوط ويه الزاوية الدقيقة', () {
    final p = page(w: 400, h: 300);
    final r = rotateImage(p, 1, 0);
    expect([r.width, r.height], [300, 400]);
    expect([rotateImage(p, -1, 0).width, rotateImage(p, 4, 0).width], [300, 400]);
  });

  test('التعديل التلقائي يلگى الميلان بدقة، وبعد التعديل الصورة عدلة', () {
    final p = page();
    expect(detectSkew(p).abs(), lessThanOrEqualTo(0.1));
    for (final t in [3.0, -6.5, 1.2, -0.8, 12.0]) {
      final skewed = rotateFine(p, t);
      final d = detectSkew(skewed);
      expect((d + t).abs(), lessThanOrEqualTo(0.15), reason: 'ميلان $t ← لگى $d');
      final fixed = rotateFine(skewed, d);
      expect(detectSkew(fixed).abs(), lessThanOrEqualTo(0.15), reason: 'بعد التعديل ($t)');
    }
  });

  testWidgets('التدوير الدقيق بنفس الصفحة: الأزرار بعُشر الدرجة، 90 يمين، التطبيق والإلغاء', (t) async {
    final src = Uint8List.fromList(img.encodePng(page(w: 400, h: 300)));
    Uint8List? got;
    var done = 0;
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: RotateTool(
          bytes: src,
          onDone: (b) {
            done++;
            got = b;
          },
        ),
      ),
    ));
    for (var i = 0; i < 20; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await t.pump(const Duration(milliseconds: 50));
    }
    String angle() => (t.widget(find.byKey(const Key('rot_angle'))) as Text).data!;
    expect(angle(), '0.0°');
    await t.tap(find.byKey(const Key('rot_p1')));
    await t.tap(find.byKey(const Key('rot_p1')));
    await t.tap(find.byKey(const Key('rot_p01')));
    await t.pump();
    expect(angle(), '+2.1°');
    await t.tap(find.byKey(const Key('rot_m01')));
    await t.tap(find.byKey(const Key('rot_m01')));
    await t.tap(find.byKey(const Key('rot_m01')));
    await t.tap(find.byKey(const Key('rot_m1')));
    await t.tap(find.byKey(const Key('rot_m1')));
    await t.pump();
    expect(angle(), '-0.2°', reason: 'بدون أخطاء تقريب (عشري)');
    // إلغاء: يرجع بدون صورة
    await t.ensureVisible(find.byKey(const Key('rot_cancel')));
    await t.tap(find.byKey(const Key('rot_cancel')));
    await t.pump();
    expect(done, 1);
    expect(got, isNull);
    await t.tap(find.byKey(const Key('rot_reset')));
    await t.tap(find.byKey(const Key('rot_right')));
    await t.pump();
    await t.ensureVisible(find.byKey(const Key('rot_apply')));
    await t.tap(find.byKey(const Key('rot_apply')));
    for (var i = 0; i < 200 && got == null; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await t.pump(const Duration(milliseconds: 50));
    }
    expect(got, isNotNull);
    final out = img.decodeImage(got!)!;
    expect([out.width, out.height], [300, 400], reason: '90 يمين');
  });

  test('التطبيق بالخيط الثاني نفس الدالة: ميلان + قص', () {
    final src = Uint8List.fromList(img.encodePng(page(w: 400, h: 300)));
    final out = img.decodeImage(rotateBytesForTest(src, 0, 5, crop: true))!;
    final (cw, ch) = innerCropSize(400, 300, 5);
    expect(out.width, cw.floor());
    expect(out.height, ch.floor());
  });
}
