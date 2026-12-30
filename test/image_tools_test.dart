import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:nexa/core/image/image_tools.dart';
import 'package:nexa/features/image_tools/image_tools_screen.dart';

/// صورة اختبار: خلفية بيضاء ومربع أحمر بالوسط ونقطة زرقاء بالزاوية اليسرى العليا من المربع.
Uint8List sample({int w = 200, int h = 100, bool png = true}) {
  final im = img.Image(width: w, height: h);
  img.fill(im, color: img.ColorRgb8(255, 255, 255));
  img.fillRect(im, x1: w ~/ 4, y1: h ~/ 4, x2: w * 3 ~/ 4, y2: h * 3 ~/ 4, color: img.ColorRgb8(220, 20, 20));
  img.fillRect(im, x1: w ~/ 4, y1: h ~/ 4, x2: w ~/ 4 + 5, y2: h ~/ 4 + 5, color: img.ColorRgb8(0, 0, 255));
  return png ? img.encodePng(im) : img.encodeJpg(im, quality: 95);
}

img.Image dec(Uint8List b) => img.decodeImage(b)!;

void main() {
  test('تحويل الصيغة: PNG ← JPG/BMP/TIFF/GIF وترجع تنقرأ بنفس الأبعاد', () {
    final src = sample();
    for (final f in ImgFormat.values) {
      final out = convertImage((bytes: src, to: f, quality: 90));
      expect(formatOf(out), f, reason: f.label);
      final d = dec(out);
      expect((d.width, d.height), (200, 100), reason: f.label);
    }
    expect(outName('صورة.png', ImgFormat.jpg), 'صورة.jpg');
    expect(outName('a.b.png', ImgFormat.tiff, 'مضغوطة'), 'a.b - مضغوطة.tiff');
    expect(() => convertImage((bytes: Uint8List.fromList([1, 2, 3]), to: ImgFormat.png, quality: 90)), throwsA(isA<ImageToolError>()));
  });

  test('JPG من صورة شفافة: الشفاف يصير أبيض مو أسود', () {
    final t = img.Image(width: 10, height: 10, numChannels: 4);
    final out = dec(convertImage((bytes: img.encodePng(t), to: ImgFormat.jpg, quality: 95)));
    expect(out.getPixel(5, 5).r, greaterThan(240));
  });

  test('تغيير الحجم: بالنسبة، وبالعرض مع النسبة، وبدون نسبة، والحدود', () {
    final src = sample();
    var d = dec(resizeImage((bytes: src, width: null, height: null, percent: 50, keepRatio: true)));
    expect((d.width, d.height), (100, 50));
    d = dec(resizeImage((bytes: src, width: 400, height: null, percent: null, keepRatio: true)));
    expect((d.width, d.height), (400, 200));
    d = dec(resizeImage((bytes: src, width: 100, height: 100, percent: null, keepRatio: true)));
    expect((d.width, d.height), (100, 50), reason: 'يدخل بالإطار بدون تمطيط');
    d = dec(resizeImage((bytes: src, width: 50, height: 80, percent: null, keepRatio: false)));
    expect((d.width, d.height), (50, 80));
    expect(formatOf(resizeImage((bytes: src, width: 10, height: null, percent: null, keepRatio: true))), ImgFormat.png, reason: 'نفس الصيغة');
    expect(() => resizeImage((bytes: src, width: null, height: null, percent: null, keepRatio: true)), throwsA(isA<ImageToolError>()));
    expect(() => resizeImage((bytes: src, width: 30000, height: null, percent: null, keepRatio: true)), throwsA(isA<ImageToolError>()));
  });

  test('الضغط: الحجم يصغر بالجودة الأقل، وأطول ضلع يتصغر', () {
    final big = img.Image(width: 800, height: 600);
    for (var y = 0; y < 600; y++) {
      for (var x = 0; x < 800; x++) {
        big.setPixelRgb(x, y, (x * 7 + y * 3) % 256, (x * y) % 256, (y * 5) % 256);
      }
    }
    final src = img.encodePng(big);
    final hi = compressImage((bytes: src, quality: 95, maxSide: 0));
    final lo = compressImage((bytes: src, quality: 40, maxSide: 0));
    expect(lo.length, lessThan(hi.length));
    expect(hi.length, lessThan(src.length));
    final small = dec(compressImage((bytes: src, quality: 80, maxSide: 400)));
    expect((small.width, small.height), (400, 300));
    expect(formatOf(lo), ImgFormat.jpg);
  });

  test('التدوير والقلب: الأبعاد تنقلب، والنقطة الزرقاء تنتقل لمكانها الصحيح', () {
    final src = sample();
    final r = dec(transformImage((bytes: src, quarters: 1, flipH: false, flipV: false)));
    expect((r.width, r.height), (100, 200));
    final fh = dec(transformImage((bytes: src, quarters: 0, flipH: true, flipV: false)));
    // النقطة الزرقاء كانت عند (52،27) ← بالقلب الأفقي تصير عند (147،27)
    expect(fh.getPixel(147, 27).b, greaterThan(200));
    expect(fh.getPixel(52, 27).b, lessThan(100));
    final fv = dec(transformImage((bytes: src, quarters: 0, flipH: false, flipV: true)));
    expect(fv.getPixel(52, 72).b, greaterThan(200));
  });

  test('الألوان: الإضاءة ترفع السطوع، والتشبع صفر يعطي رمادي، والحدّة ما تغيّر الأبعاد', () {
    final src = sample();
    double mean(img.Image im) {
      var s = 0.0;
      for (final p in im) {
        s += (p.r + p.g + p.b) / 3;
      }
      return s / (im.width * im.height);
    }

    final base = mean(dec(src));
    final bright = dec(adjustImage((bytes: src, brightness: 1.5, contrast: 1, saturation: 1, sharpness: 0)));
    expect(mean(bright), greaterThan(base));
    final gray = dec(adjustImage((bytes: src, brightness: 1, contrast: 1, saturation: 0, sharpness: 0)));
    final p = gray.getPixel(100, 50);
    expect((p.r - p.g).abs(), lessThan(4));
    expect((p.g - p.b).abs(), lessThan(4));
    final sharp = dec(adjustImage((bytes: src, brightness: 1, contrast: 1, saturation: 1, sharpness: 1)));
    expect((sharp.width, sharp.height), (200, 100));
  });

  test('إزالة الخلفية: البيضاء تصير شفافة أو بلون جديد، والمربع الأحمر يبقى', () {
    final src = sample();
    final (png, share) = removeBackground((bytes: src, tolerance: 25, replace: null));
    final d = dec(png);
    expect(d.getPixel(2, 2).a, 0, reason: 'الزاوية شفافة');
    expect(d.getPixel(100, 50).a, 255, reason: 'المربع باقٍ');
    expect(d.getPixel(100, 50).r, greaterThan(200));
    expect(share, closeTo(0.75, 0.02), reason: 'ثلاثة أرباع الصورة خلفية');
    final (jpg, _) = removeBackground((bytes: src, tolerance: 25, replace: 0x1E66D0));
    final j = dec(jpg);
    expect(j.getPixel(2, 2).b, greaterThan(180), reason: 'الخلفية زرقاء');
    expect(j.getPixel(100, 50).r, greaterThan(180), reason: 'المربع أحمر');
    // صورة بلا خلفية موحّدة: ما ينشال شي تقريباً
    final noisy = img.Image(width: 60, height: 60);
    for (final px in noisy) {
      px.setRgb((px.x * 37) % 256, (px.y * 59) % 256, (px.x * px.y) % 256);
    }
    final (_, s2) = removeBackground((bytes: img.encodePng(noisy), tolerance: 10, replace: null));
    expect(s2, lessThan(0.05));
  });

  test('دمج الصور: جنب بعض بنفس الارتفاع، فوق بعض بنفس العرض، وشبكة', () {
    final a = sample(w: 200, h: 100), b = sample(w: 100, h: 100);
    var m = dec(mergeImages((images: [a, b], layout: MergeLayout.horizontal, gap: 10, background: 0xFFFFFF)));
    expect((m.width, m.height), (200 + 100 + 10, 100));
    m = dec(mergeImages((images: [a, b], layout: MergeLayout.vertical, gap: 0, background: 0xFFFFFF)));
    expect((m.width, m.height), (200, 100 + 200));
    m = dec(mergeImages((images: [a, b, a], layout: MergeLayout.grid, gap: 4, background: 0)));
    expect((m.width, m.height), (2 * 200 + 4, 2 * 200 + 4));
    expect(() => mergeImages((images: [a], layout: MergeLayout.grid, gap: 0, background: 0)), throwsA(isA<ImageToolError>()));
  });

  test('تحسين الجودة: الأبعاد تتضاعف، وبحد أقصى 8000', () {
    final d = dec(enhanceImage((bytes: sample(), scale: 2)));
    expect((d.width, d.height), (400, 200));
    final huge = img.encodePng(img.Image(width: 6000, height: 10));
    final e = dec(enhanceImage((bytes: huge, scale: 2)));
    expect(e.width, 8000);
  });

  test('معلومات الصورة: الصيغة والأبعاد والدقة والنسبة والحجم', () {
    final src = sample(png: false);
    final i = imageInfo(src);
    expect(i.format, 'JPG');
    expect((i.width, i.height), (200, 100));
    expect(i.ratio, '2:1');
    expect(i.bytes, src.length);
    expect(i.megapixels, closeTo(0.02, 0.0001));
    expect(() => imageInfo(Uint8List(4)), throwsA(isA<ImageToolError>()));
  });

  testWidgets('شاشة أدوات الصور: كل الأدوات تبين بشرحها', (t) async {
    t.view.physicalSize = const Size(1280, 2600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(const MaterialApp(home: Directionality(textDirection: TextDirection.rtl, child: ImageToolsScreen())));
    await t.pumpAndSettle();
    for (final tool in imageTools) {
      expect(find.byKey(Key('imgtool_${tool.id}')), findsOneWidget, reason: tool.title);
      expect(find.text(tool.help), findsOneWidget, reason: tool.title);
    }
    expect(imageTools.length, 14);
    expect(t.takeException(), isNull);
  });
}
