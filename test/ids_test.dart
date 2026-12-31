import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:nexa/core/ids/layout.dart';
import 'package:nexa/core/ids/scan.dart';
import 'package:nexa/core/ids/templates.dart';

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

    test('بطاقة بيها شريط ملون غامق فوك (مثل الهوية): الإطار يشمل الشريط', () {
      final im = img.Image(width: 600, height: 450);
      img.fill(im, color: img.ColorRgb8(110, 90, 70)); // ميز خشب
      // جسم البطاقة فاتح، والربع الأعلى أزرق غامق
      img.fillRect(im, x1: 150, y1: 100, x2: 450, y2: 340, color: img.ColorRgb8(235, 240, 250));
      img.fillRect(im, x1: 150, y1: 100, x2: 450, y2: 150, color: img.ColorRgb8(30, 90, 160));
      final q = detectDocument(im)!;
      expect(q[0].y, closeTo(100 / 450, 0.03), reason: 'الحافة العليا فوك الشريط الأزرق');
      expect(q[2].y, closeTo(340 / 450, 0.03));
      expect(q[0].x, closeTo(150 / 600, 0.03));
    });

    test('صورة عادية (وجه، كوب، قطة، سماء) ليست ورقة، والكتاب الممسوح ورقة', () {
      for (final n in ['coffee.jpg', 'cat.jpg', 'astronaut.jpg', 'rocket.jpg', 'camera.jpg']) {
        expect(detectDocument(img.decodeImage(File('test/fixtures/photos/$n').readAsBytesSync())!), isNull, reason: n);
      }
      // كتاب حقيقي موضوع على طاولة خشب
      final desk = img.copyResize(img.decodeImage(File('test/fixtures/photos/coffee.jpg').readAsBytesSync())!, width: 900, height: 1200);
      final page = img.copyResize(img.decodeImage(File('test/fixtures/ai_letter_outgoing.jpg').readAsBytesSync())!, width: 620, height: 877);
      for (final p in desk) {
        p.setRgb(p.r * 0.2 + 70, p.g * 0.2 + 40, p.b * 0.2 + 25);
      }
      img.compositeImage(desk, page, dstX: 130, dstY: 150);
      final q = detectDocument(desk)!;
      expect([q[0].x, q[0].y, q[2].x, q[2].y], [closeTo(130 / 900, 0.03), closeTo(150 / 1200, 0.03), closeTo(750 / 900, 0.03), closeTo(1027 / 1200, 0.03)]);
    });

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

  group('أوضاع الوضوح بدون هالات', () {
    // صفحة: خلفية + مربع ملون كبير + خطوط "كتابة"
    img.Image page({required int bg, required int text, bool shadow = false}) {
      final im = img.Image(width: 600, height: 800);
      for (final p in im) {
        final s = shadow ? 0.55 + 0.45 * p.x / 600 : 1.0;
        p
          ..r = bg * s
          ..g = bg * s
          ..b = bg * s;
      }
      img.fillRect(im, x1: 60, y1: 60, x2: 160, y2: 160, color: img.ColorRgb8(210, 40, 40));
      for (var i = 0; i < 12; i++) {
        final y = 220 + i * 45;
        for (var x = 60; x < 540; x += 18) {
          img.fillRect(im, x1: x, y1: y, x2: x + 10, y2: y + 14,
              color: img.ColorRgb8((text * (shadow ? 0.55 + 0.45 * x / 600 : 1)).round(), (text * (shadow ? 0.55 + 0.45 * x / 600 : 1)).round(), (text * (shadow ? 0.55 + 0.45 * x / 600 : 1)).round()));
        }
      }
      return im;
    }

    test('أصلي = نفس الصورة بالضبط', () {
      final im = page(bg: 240, text: 30);
      final o = enhance(im, ScanMode.original);
      for (final xy in [(10, 10), (65, 65), (64, 224), (300, 500)]) {
        expect(o.getPixel(xy.$1, xy.$2), im.getPixel(xy.$1, xy.$2));
      }
    });

    test('ورقة بظل: الخلفية بيضاء بالجهتين والكتابة غامقة وبدون هالات', () {
      final im = page(bg: 235, text: 40, shadow: true);
      for (final m in [ScanMode.enhanced, ScanMode.gray]) {
        final o = enhance(im, m);
        expect(o.getPixel(20, 400).r, greaterThan(240), reason: '$m يسار (بالظل)');
        expect(o.getPixel(580, 400).r, greaterThan(240), reason: '$m يمين');
        expect(o.getPixel(64, 226).r, lessThan(110), reason: '$m كتابة بالظل');
        expect(o.getPixel(514, 226).r, lessThan(110), reason: '$m كتابة');
        expect(o.getPixel(74, 240).r, greaterThan(225), reason: '$m جنب الكتابة: بدون هالة');
        expect(o.getPixel(170, 110).r, greaterThan(225), reason: '$m جنب المربع: بدون هالة');
      }
      final c = enhance(im, ScanMode.enhanced).getPixel(110, 110);
      expect(c.r, greaterThan(c.g + 60), reason: 'المربع الأحمر يبقى أحمر');
      final bw = enhance(im, ScanMode.blackWhite);
      expect(bw.getPixel(20, 400).r, 255);
      expect(bw.getPixel(64, 226).r, 0);
      expect(bw.getPixel(74, 240).r, 255);
    });

    test('شاشة فاتحة: الألوان ثابتة والمربع ما يصير بيه توهج', () {
      final im = page(bg: 248, text: 25);
      final o = enhance(im, ScanMode.enhanced);
      final center = o.getPixel(110, 110), edge = o.getPixel(64, 64);
      expect(center.r, greaterThan(150));
      expect(center.g, lessThan(90));
      expect((center.r - edge.r).abs(), lessThan(25), reason: 'نص المربع مثل حافته (بدون توهج)');
      expect(o.getPixel(170, 110).r, greaterThan(240));
    });

    test('شاشة داكنة: تبقى داكنة والكتابة فاتحة وبدون هالات، والأبيض والأسود ينقلب', () {
      final im = page(bg: 20, text: 230);
      for (final m in [ScanMode.enhanced, ScanMode.gray]) {
        final o = enhance(im, m);
        expect(o.getPixel(20, 400).r, lessThan(40), reason: '$m الخلفية');
        expect(o.getPixel(64, 226).r, greaterThan(200), reason: '$m الكتابة');
        expect(o.getPixel(170, 110).r, lessThan(60), reason: '$m جنب المربع');
        expect(o.getPixel(74, 240).r, lessThan(60), reason: '$m جنب الكتابة');
      }
      final bw = enhance(im, ScanMode.blackWhite);
      expect(bw.getPixel(20, 400).r, 255, reason: 'خلفية بيضاء');
      expect(bw.getPixel(64, 226).r, 0, reason: 'كتابة سودة');
    });
  });

  group('مراجعة المستمسكات', () {
    test('على وجهي الورقة بدون بطاقة بوجهين: ما تنطبع صفحات ظهر فارغة', () {
      final l = layoutItems([const LayoutItem(w: 210, h: 297, copies: 2)], mode: LayoutMode.duplex);
      expect(l.pages.length, 2);
      expect(l.pages.every((p) => p.isNotEmpty), isTrue);
    });

    test('زوايا مسحوبة بغير ترتيب تترتب (أعلى يسار، أعلى يمين، أسفل يمين، أسفل يسار)', () {
      const crossed = [NPoint(0.9, 0.1), NPoint(0.1, 0.1), NPoint(0.9, 0.9), NPoint(0.1, 0.9)];
      final q = orderQuad(crossed);
      expect([for (final p in q) [p.x, p.y]], [
        [0.1, 0.1],
        [0.9, 0.1],
        [0.9, 0.9],
        [0.1, 0.9],
      ]);
      // المرتبة أصلاً تبقى نفسها
      expect(orderQuad(fullQuad).first.x, fullQuad.first.x);
    });

    test('صورة رمادية أو بلوحة ألوان تنقرا RGB، والملف الخربان يرجع null', () {
      final g = img.Image(width: 40, height: 30, numChannels: 1);
      img.fill(g, color: img.ColorRgb8(200, 200, 200));
      final d = decodeForScan(img.encodePng(g))!;
      expect(d.numChannels, greaterThanOrEqualTo(3));
      expect(d.getPixel(5, 5).r, 200);
      expect(decodeForScan(Uint8List.fromList([1, 2, 3, 4])), isNull);
      expect(detectDocument(img.Image(width: 4, height: 4)), isNull);
    });
  });
}
