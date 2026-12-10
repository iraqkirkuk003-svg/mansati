import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:mansati/core/ids/layout.dart';
import 'package:mansati/core/ids/scan.dart';
import 'package:mansati/core/ids/templates.dart';

void main() {
  group('ترتيب المستمسكات على A4', () {
    test('بطاقة وطنية وجه وظهر بنفس الصفحة: قياس حقيقي، داخل الهوامش، بدون تداخل', () {
      final l = layoutItems([const LayoutItem(w: 85.6, h: 54, twoSided: true, copies: 3)]);
      expect(l.pages.length, 1);
      final p = l.pages.first;
      expect(p.length, 6);
      for (final a in p) {
        expect(a.rect.w, closeTo(85.6, 1e-9));
        expect(a.rect.h, closeTo(54, 1e-9));
        expect(a.rect.x, greaterThanOrEqualTo(10 - 1e-9));
        expect(a.rect.right, lessThanOrEqualTo(200 + 1e-9));
        expect(a.rect.bottom, lessThanOrEqualTo(287 + 1e-9));
        for (final b in p) {
          if (!identical(a, b)) expect(a.rect.overlaps(b.rect), isFalse);
        }
      }
      // الوجه على اليمين والظهر جنبه
      final first = p.where((x) => !x.back).first.rect;
      final firstBack = p.where((x) => x.back).first.rect;
      expect(first.x, greaterThan(firstBack.x));
      expect(first.y, firstBack.y);
    });

    test('طباعة على الوجهين: الظهر بنفس مكان الوجه بعد القلب', () {
      final l = layoutItems(
        [const LayoutItem(w: 85.6, h: 54, twoSided: true, copies: 4)],
        mode: LayoutMode.duplex,
      );
      expect(l.pages.length, 2);
      final front = l.pages[0], back = l.pages[1];
      expect(front.length, 4);
      expect(back.length, 4);
      for (var i = 0; i < 4; i++) {
        final f = front[i].rect, b = back[i].rect;
        expect(b.y, f.y);
        expect(b.x, closeTo(210 - f.x - f.w, 1e-9));
        expect(back[i].back, isTrue);
      }
    });

    test('صفحات إضافية إذا ما يكفي المكان، وA4 كامل ينصغر داخل الهامش', () {
      final many = layoutItems([const LayoutItem(w: 85.6, h: 54, twoSided: true, copies: 12)]);
      expect(many.pages.length, 3); // 5 وحدات بالصفحة
      final a4 = layoutItems([const LayoutItem(w: 210, h: 297)]);
      final r = a4.pages.single.single;
      expect(r.scale, lessThan(1));
      expect(r.rect.w / r.rect.h, closeTo(210 / 297, 1e-6));
    });

    test('صور شخصية 3×4 كثيرة بصفحة وحدة', () {
      final l = layoutItems([const LayoutItem(w: 30, h: 40, copies: 12)], gap: 4);
      expect(l.pages.length, 1);
      expect(l.pages.single.length, 12);
    });

    test('القوالب الجاهزة', () {
      final n = builtInTemplates.firstWhere((t) => t.id == 'national');
      expect(n.widthMm, 85.6);
      expect(n.twoSided, isTrue);
      expect(builtInTemplates.firstWhere((t) => t.id == 'residence_cert').heightMm, 297);
    });
  });

  group('الماسح', () {
    img.Image scene({required bool lightDoc}) {
      final im = img.Image(width: 600, height: 450);
      img.fill(im, color: lightDoc ? img.ColorRgb8(40, 45, 50) : img.ColorRgb8(235, 235, 230));
      img.fillPolygon(im,
          vertices: [img.Point(120, 90), img.Point(470, 70), img.Point(500, 330), img.Point(100, 360)],
          color: lightDoc ? img.ColorRgb8(245, 245, 240) : img.ColorRgb8(30, 60, 120));
      return im;
    }

    for (final light in [true, false]) {
      test('يكتشف حواف ${light ? 'ورقة فاتحة' : 'بطاقة غامقة'} تلقائياً', () {
        final im = scene(lightDoc: light);
        final q = detectDocument(im);
        expect(q, isNotNull);
        final expected = [
          const NPoint(120 / 600, 90 / 450),
          const NPoint(470 / 600, 70 / 450),
          const NPoint(500 / 600, 330 / 450),
          const NPoint(100 / 600, 360 / 450),
        ];
        for (var i = 0; i < 4; i++) {
          expect(q![i].x, closeTo(expected[i].x, 0.03), reason: 'زاوية $i x');
          expect(q[i].y, closeTo(expected[i].y, 0.03), reason: 'زاوية $i y');
        }
      });
    }

    test('ما يخترع إطار لصورة فارغة', () {
      final im = img.Image(width: 300, height: 200);
      img.fill(im, color: img.ColorRgb8(128, 128, 128));
      expect(detectDocument(im), isNull);
    });

    test('تعديل الميلان بالحجم المطلوب + كل أوضاع الوضوح', () {
      final im = scene(lightDoc: true);
      final q = detectDocument(im)!;
      final r = rectify(im, q, 856, 540);
      expect(r.width, 856);
      expect(r.height, 540);
      // المنطقة المقصوصة أغلبها فاتحة (الورقة نفسها)
      final c = r.getPixel(428, 270);
      expect(c.r, greaterThan(200));
      for (final m in ScanMode.values) {
        final e = enhance(r, m);
        expect(e.width, 856);
        expect(e.height, 540);
      }
      final bw = enhance(r, ScanMode.blackWhite);
      final v = bw.getPixel(428, 270).r;
      expect(v == 0 || v == 255, isTrue);
    });
  });
}
