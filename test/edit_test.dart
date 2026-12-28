import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:nexa/core/edit/docx_edit.dart';
import 'package:nexa/core/edit/inpaint.dart';
import 'package:nexa/core/ooxml/docx_parser.dart';
import 'package:nexa/features/image_edit/image_edit_screen.dart' show fitForEdit, maxEditSide;

void main() {
  final out = Directory('build/test_out')..createSync(recursive: true);

  test('محرر الوورد: تغيير فقرة مع بقاء التنسيق، وخلية جدول', () {
    final b = File('test/fixtures/sample.docx').readAsBytesSync();
    final ps = docxParagraphs(b);
    final name = ps.firstWhere((p) => p.text.startsWith('الاسم'));
    final cell = ps.firstWhere((p) => p.text == '123456');
    expect(cell.inTable, isTrue);
    final edited = setDocxParagraphs(b, {name.index: 'الاسم: عبد الأمير كاظم', cell.index: '654321'});
    File('${out.path}/edited.docx').writeAsBytesSync(edited);
    final d = parseDocx(edited);
    final p = d.blocks.whereType<DocParagraph>().firstWhere((p) => p.plainText.startsWith('الاسم'));
    expect(p.plainText, 'الاسم: عبد الأمير كاظم');
    expect(p.runs.first.bold, isTrue); // تنسيق أول كلمة
    expect(d.plainText, contains('654321'));
    expect(d.plainText.contains('123456'), isFalse);
    expect(docxParagraphs(edited).length, ps.length);
  });

  test('مسح الكتابة من الصورة: الخلفية ترجع مكانها', () {
    final im = img.Image(width: 120, height: 80);
    img.fill(im, color: img.ColorRgb8(220, 200, 180));
    img.fillRect(im, x1: 40, y1: 30, x2: 80, y2: 45, color: img.ColorRgb8(10, 10, 10)); // "كتابة"
    final mask = maskFromStrokes(120, 80, [
      [(0.30, 0.47), (0.70, 0.47)],
    ], 0.2);
    final res = inpaint(im, mask);
    final p = res.getPixel(60, 37);
    expect((p.r - 220).abs(), lessThan(6));
    expect((p.g - 200).abs(), lessThan(6));
    expect((p.b - 180).abs(), lessThan(6));
    // خارج القناع ما يتغير
    expect(res.getPixel(5, 5).r, 220);
  });

  test('مسح كتابة من ورقة بحبيبات وتدرّج: ما يبقى أثر غامق، واللون مثل الورق، والخط القريب يبقى', () {
    const w = 1400, h = 900;
    final im = img.Image(width: w, height: h);
    var seed = 1;
    int rnd() => (seed = (seed * 1103515245 + 12345) & 0x7fffffff) % 9 - 4;
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final v = 235 - 20 * x ~/ w + rnd();
        im.setPixelRgb(x, y, v, v - 5, v - 15);
      }
    }
    img.fillRect(im, x1: 220, y1: 300, x2: 860, y2: 360, color: img.ColorRgb8(20, 20, 30)); // كتابة
    img.fillRect(im, x1: 0, y1: 499, x2: w - 1, y2: 501, color: img.ColorRgb8(60, 60, 60)); // خط جدول
    final mask = maskFromStrokes(w, h, [
      [(190 / w, 330 / h), (880 / w, 330 / h)],
    ], 95 / w);
    final sw = Stopwatch()..start();
    final res = inpaint(im, mask);
    sw.stop();
    var minL = 255, sum = 0, n = 0;
    for (var y = 305; y < 356; y++) {
      for (var x = 225; x < 856; x++) {
        final p = res.getPixel(x, y);
        final l = p.r.toInt();
        if (l < minL) minL = l;
        sum += l;
        n++;
      }
    }
    expect(minL, greaterThan(190), reason: 'ما يبقى أثر من الكتابة');
    expect((sum / n - 226).abs(), lessThan(8), reason: 'لون الورق حول المكان');
    expect(res.getPixel(500, 500).r, 60, reason: 'الخط برا القناع يبقى');
    expect(sw.elapsedMilliseconds, lessThan(5000));
    File('${out.path}/erased_doc.png').writeAsBytesSync(img.encodePng(res));
  });

  test('مسح على صورة كبيرة (12 ميگابكسل) يخلص بسرعة وبنفس الدقة', () {
    final im = img.Image(width: 4000, height: 3000);
    img.fill(im, color: img.ColorRgb8(200, 210, 220));
    img.fillRect(im, x1: 1000, y1: 1000, x2: 1600, y2: 1100, color: img.ColorRgb8(0, 0, 0));
    final mask = maskFromStrokes(4000, 3000, [
      [(0.24, 0.35), (0.41, 0.35)],
    ], 0.05);
    final sw = Stopwatch()..start();
    final res = inpaint(im, mask);
    expect(sw.elapsedMilliseconds, lessThan(15000));
    expect(res.width, 4000);
    expect(res.getPixel(1300, 1050).r.toInt(), closeTo(200, 3));
  });

  test('شيين بزاويتين متباعدتين بصورة كبيرة: كل واحد ينعالج لحاله (ذاكرة قليلة) والاثنين ينمسحون', () {
    final im = img.Image(width: 4096, height: 3072);
    img.fill(im, color: img.ColorRgb8(200, 210, 220));
    img.fillRect(im, x1: 100, y1: 100, x2: 300, y2: 160, color: img.ColorRgb8(0, 0, 0));
    img.fillRect(im, x1: 3700, y1: 2850, x2: 3900, y2: 2910, color: img.ColorRgb8(0, 0, 0));
    final mask = maskFromStrokes(4096, 3072, [
      [(90 / 4096, 130 / 3072), (310 / 4096, 130 / 3072)],
      [(3690 / 4096, 2880 / 3072), (3910 / 4096, 2880 / 3072)],
    ], 0.03);
    final regions = maskRegions(mask, 4096, 3072);
    expect(regions.length, 2);
    for (final (x0, y0, x1, y1) in regions) {
      expect((x1 - x0) * (y1 - y0), lessThan(4096 * 3072 ~/ 20), reason: 'مربع صغير مو الصورة كلها');
    }
    final sw = Stopwatch()..start();
    final res = inpaint(im, mask);
    expect(sw.elapsedMilliseconds, lessThan(15000));
    expect(res.getPixel(200, 130).r.toInt(), closeTo(200, 4));
    expect(res.getPixel(3800, 2880).r.toInt(), closeTo(200, 4));
  });

  test('صورة هاتف كبيرة (50 ميگابكسل) تتصغر للتعديل لـ 4096 والصغيرة تبقى مثل ما هي', () {
    final big = img.Image(width: 8160, height: 6120);
    img.fill(big, color: img.ColorRgb8(90, 120, 150));
    final (b, shrunk) = fitForEdit(Uint8List.fromList(img.encodeJpg(big, quality: 70)));
    expect(shrunk, isTrue);
    final d = img.decodeImage(b)!;
    expect(d.width, maxEditSide);
    expect(d.height, closeTo(6120 * maxEditSide / 8160, 2));
    final small = Uint8List.fromList(img.encodePng(img.Image(width: 800, height: 600)));
    final (s2, shrunk2) = fitForEdit(small);
    expect(shrunk2, isFalse);
    expect(identical(s2, small), isTrue);
  });

  test('مسح كتابة فوق خط جدول: الخط يرجع متصل، وما يطلع ظل رمادي من الخطوط القريبة', () {
    final im = img.Image(width: 600, height: 300);
    img.fill(im, color: img.ColorRgb8(235, 232, 225));
    img.fillRect(im, x1: 0, y1: 150, x2: 599, y2: 151, color: img.ColorRgb8(70, 70, 70)); // خط الجدول
    img.fillRect(im, x1: 0, y1: 110, x2: 599, y2: 111, color: img.ColorRgb8(70, 70, 70)); // خط قريب فوق
    img.fillRect(im, x1: 200, y1: 125, x2: 400, y2: 160, color: img.ColorRgb8(15, 15, 20)); // كتابة على الخط
    final mask = maskFromStrokes(600, 300, [
      [(190 / 600, 143 / 300), (410 / 600, 143 / 300)],
    ], 46 / 600);
    final res = inpaint(im, mask);
    // الخط موصول وسط المكان الممسوح
    expect(res.getPixel(300, 150).r.toInt(), lessThan(110));
    expect(res.getPixel(300, 151).r.toInt(), lessThan(110));
    // فوق وجوه الخط: لون الورق مو رمادي
    expect(res.getPixel(300, 135).r.toInt(), greaterThan(215));
    expect(res.getPixel(300, 158).r.toInt(), greaterThan(215));
    // الخط الي فوق برا القناع ما تغير
    expect(res.getPixel(300, 110).r.toInt(), 70);
  });

  test('ماسح الكائنات بالورق: ما تبقى حواف الحروف، ما ينرسم خط مكان كلمة، والي ما تلون ما يتغير، والملمس ورق حقيقي', () {
    const w = 900, h = 500;
    final im = img.Image(width: w, height: h);
    var seed = 3;
    int rnd() => (seed = (seed * 1103515245 + 12345) & 0x7fffffff) % 7 - 3;
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final v = 232 + rnd();
        im.setPixelRgb(x, y, v, v - 4, v - 12);
      }
    }
    // سطر كتابة (حروف متقطعة) يعبر الصورة، وكل حرف بحافة رمادية (مثل التصوير)
    for (var x = 40; x < w - 40; x += 24) {
      img.fillRect(im, x1: x - 2, y1: 198, x2: x + 18, y2: 222, color: img.ColorRgb8(150, 148, 142));
      img.fillRect(im, x1: x, y1: 200, x2: x + 16, y2: 220, color: img.ColorRgb8(25, 25, 30));
    }
    // خط جدول بعيد 30 بكسل
    img.fillRect(im, x1: 0, y1: 260, x2: w - 1, y2: 261, color: img.ColorRgb8(60, 60, 60));
    // ختم تحت
    img.fillCircle(im, x: 450, y: 380, radius: 40, color: img.ColorRgb8(40, 60, 150));
    final before = img.Image.from(im);
    // يمسح كلمة بالنص: التلوين أصغر من الكتابة بشوية (الحواف برّه التلوين)
    final mask = maskFromStrokes(w, h, [
      [(330 / w, 210 / h), (560 / w, 210 / h)],
    ], 20 / w);
    final res = inpaint(im, mask);
    var minL = 255.0, sum = 0.0, n = 0;
    for (var y = 197; y <= 223; y++) {
      for (var x = 340; x <= 550; x++) {
        final p = res.getPixel(x, y);
        final l = 0.299 * p.r + 0.587 * p.g + 0.114 * p.b;
        minL = math.min(minL, l);
        sum += l;
        n++;
      }
    }
    if (minL <= 200) {
      // تشخيص بالـ CI: وين الغامق
      var bx0 = w, by0 = h, bx1 = 0, by1 = 0, cnt = 0;
      for (var y = 190; y <= 230; y++) {
        for (var x = 300; x <= 600; x++) {
          final p = res.getPixel(x, y);
          if (0.299 * p.r + 0.587 * p.g + 0.114 * p.b < 200) {
            cnt++;
            bx0 = math.min(bx0, x);
            bx1 = math.max(bx1, x);
            by0 = math.min(by0, y);
            by1 = math.max(by1, y);
          }
        }
      }
      // ignore: avoid_print
      print('DIAG dark=$cnt box=($bx0,$by0)-($bx1,$by1) row210=${[for (var x = 300; x <= 600; x += 10) res.getPixel(x, 210).r.toInt()]} col450=${[for (var y = 190; y <= 230; y += 2) res.getPixel(450, y).r.toInt()]}');
    }
    expect(minL, greaterThan(200), reason: 'ماكو بقايا حروف ولا حافة رمادية ولا خط مرسوم');
    expect((sum / n - 228).abs(), lessThan(6), reason: 'لون الورق');
    // ملمس: مو لون واحد مسطح (ورق حقيقي)
    var sq = 0.0;
    for (var x = 360; x < 540; x++) {
      final d = res.getPixel(x, 210).r - res.getPixel(x + 1, 210).r;
      sq += d * d;
    }
    expect(sq / 180, greaterThan(1.0), reason: 'بيه حبيبات الورق');
    // الي ما تلون: خط الجدول، والختم، والحروف البعيدة
    for (final (x, y) in [(450, 260), (100, 261), (450, 380), (60, 210), (800, 210)]) {
      expect(res.getPixel(x, y).r, before.getPixel(x, y).r, reason: '($x,$y) ما تغير');
    }
  });

  test('إزالة شي من صورة عادية (سماء وعشب): الملمس يبقى والأفق ما ينمسح', () {
    const w = 1200, h = 800;
    final im = img.Image(width: w, height: h);
    var seed = 7;
    int rnd(int a) => (seed = (seed * 1103515245 + 12345) & 0x7fffffff) % (2 * a + 1) - a;
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        if (y < 500) {
          im.setPixelRgb(x, y, 120 + y ~/ 8 + rnd(4), 170 + y ~/ 12 + rnd(4), 230 + rnd(4));
        } else {
          im.setPixelRgb(x, y, 60 + rnd(12), 140 + rnd(12), 60 + rnd(12));
        }
      }
    }
    img.fillCircle(im, x: 600, y: 500, radius: 80, color: img.ColorRgb8(220, 30, 30));
    final mask = Uint8List(w * h);
    for (var y = 410; y <= 590; y++) {
      for (var x = 510; x <= 690; x++) {
        if ((x - 600) * (x - 600) + (y - 500) * (y - 500) <= 88 * 88) mask[y * w + x] = 1;
      }
    }
    final sw = Stopwatch()..start();
    final res = inpaint(im, mask);
    expect(sw.elapsedMilliseconds, lessThan(8000));
    // ما يبقى أحمر
    for (var y = 430; y < 580; y += 10) {
      for (var x = 530; x < 680; x += 10) {
        final p = res.getPixel(x, y);
        expect(p.r < 180 || p.g > 120, isTrue, reason: 'بقايا لون الكائن عند $x,$y');
      }
    }
    // فوق الأفق سماء وتحته عشب (مو خليط ممسوح)
    expect(res.getPixel(600, 470).b.toInt(), greaterThan(200));
    expect(res.getPixel(600, 530).g.toInt(), greaterThan(res.getPixel(600, 530).b.toInt() + 40));
    // حبيبات العشب باقية (مو لون واحد ناعم)
    var sum = 0.0, sq = 0.0, n = 0;
    for (var x = 560; x < 640; x++) {
      final v = res.getPixel(x, 560).g.toDouble();
      sum += v;
      sq += v * v;
      n++;
    }
    final sd = math.sqrt(sq / n - (sum / n) * (sum / n));
    expect(sd, greaterThan(3), reason: 'ملمس العشب');
  });
}
