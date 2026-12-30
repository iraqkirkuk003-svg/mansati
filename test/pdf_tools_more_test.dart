import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:nexa/core/ai/summarize.dart';
import 'package:nexa/core/convert/pdf_builder.dart' show PdfFonts;
import 'package:nexa/core/convert/pdf_tools.dart' show pdfToText;
import 'package:nexa/core/pdf/pdf_crypt.dart';
import 'package:nexa/core/pdf/pdf_edit.dart';
import 'package:nexa/core/pdf/pdf_pages.dart';
import 'package:nexa/core/pdf/pdf_stamp.dart';
import 'package:nexa/features/pdf_tools/pdf_more_tools.dart' show whiteToTransparent;
import 'package:pdf/pdf.dart' show PdfPageFormat, PdfVersion;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart';

/// أدوات PDF الجديدة على ملفات حقيقية: نفتح الناتج من جديد ونقرأ نصه وبكسلاته الفعلية.
/// الملفات المحمية تُكتب في build/test_out/pdf_tools وتُفحص بعدها ببرنامج مستقل (pypdf وqpdf).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PdfFonts fonts;
  final out = Directory('build/test_out/pdf_tools')..createSync(recursive: true);
  final passwords = <String, String>{};

  setUpAll(() async {
    await pdfrxInitialize();
    ByteData bd(String f) => ByteData.sublistView(File('assets/fonts/$f').readAsBytesSync());
    fonts = PdfFonts(bd('NotoNaskhArabic-Regular.ttf'), bd('NotoNaskhArabic-Bold.ttf'));
  });

  tearDownAll(() => File('${out.path}/passwords.json').writeAsStringSync(jsonEncode(passwords)));

  Future<Uint8List> source({int pages = 3, bool compress = true, PdfVersion version = PdfVersion.pdf_1_5, Uint8List? image}) async {
    final d = pw.Document(compress: compress, version: version, title: 'تقرير تجريبي', author: 'نيكسا');
    for (var i = 0; i < pages; i++) {
      d.addPage(pw.Page(
        pageFormat: PdfPageFormat.a4,
        theme: fonts.theme,
        build: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
          pw.Text('تقرير الجرد الشهري ${i + 1}', textDirection: pw.TextDirection.rtl, style: const pw.TextStyle(fontSize: 20)),
          pw.SizedBox(height: 20),
          pw.Align(alignment: pw.Alignment.centerLeft, child: pw.Text('Monthly Report page ${i + 1}', style: const pw.TextStyle(fontSize: 14))),
          if (image != null) pw.Image(pw.MemoryImage(image), width: 120),
        ]),
      ));
    }
    return d.save();
  }

  Future<List<String>> texts(Uint8List bytes, {String? password}) async {
    var asked = 0;
    final doc = await PdfDocument.openData(bytes,
        sourceName: 'check', firstAttemptByEmptyPassword: password == null, passwordProvider: password == null ? null : () => asked++ == 0 ? password : null);
    try {
      return [for (var i = 0; i < doc.pages.length; i++) (await loadTextBlocks(doc, i)).blocks.map((b) => b.text).join('\n')];
    } finally {
      await doc.dispose();
    }
  }

  group('الحماية بكلمة مرور', () {
    Future<void> roundTrip(String name, Uint8List plain, String pwd) async {
      final enc = encryptPdf(plain, pwd);
      expect(isPdfEncrypted(enc), isTrue);
      expect(isPdfEncrypted(plain), isFalse);
      File('${out.path}/$name.plain.pdf').writeAsBytesSync(plain);
      File('${out.path}/$name.enc.pdf').writeAsBytesSync(enc);
      passwords[name] = pwd;
      // بدون كلمة المرور أو بكلمة خاطئة: لا يُفتح
      await expectLater(PdfDocument.openData(enc, sourceName: 'x'), throwsA(anything));
      await expectLater(texts(enc, password: 'غلط'), throwsA(anything));
      // بالكلمة الصحيحة: النص نفسه في كل صفحة
      expect(await texts(enc, password: pwd), await texts(plain), reason: name);
      // إزالة الحماية: ملف عادي بالنص نفسه
      final un = await decryptPdf(enc, pwd);
      expect(isPdfEncrypted(un), isFalse);
      expect(await texts(un), await texts(plain));
      await expectLater(decryptPdf(enc, 'غلط'), throwsA(isA<PdfCryptError>().having((e) => e.message, 'm', 'كلمة المرور غير صحيحة')));
    }

    test('ملف مضغوط (حاويات كائنات وجدول xref مضغوط) وكلمة مرور عربية', () async {
      await roundTrip('objstm_ar', await source(), 'كلمة سر ١٢٣');
    });

    test('ملف غير مضغوط PDF 1.4 وكلمة مرور إنجليزية طويلة', () async {
      await roundTrip('plain14_en', await source(compress: false, version: PdfVersion.pdf_1_4), 'Str0ng-Pass_2026!long-enough');
    });

    test('ملف ناتج من PDFium نفسه (بعد تعديل) وفيه صورة', () async {
      final png = img.encodePng(img.Image(width: 60, height: 40)..clear(img.ColorRgb8(200, 30, 30)));
      final edited = await addPageNumbers(await source(image: png), const PageNumberSpec(), fonts);
      await roundTrip('pdfium_img', edited, 'p@ss');
    });

    test('الصلاحيات: منع الطباعة والنسخ يغيّر قيمة P', () {
      expect(pdfPermissions(), -4);
      expect(pdfPermissions(print: false) & (1 << 2), 0);
      expect(pdfPermissions(copy: false) & (1 << 4), 0);
      expect(pdfPermissions(modify: false) & (1 << 3), 0);
    });

    test('ملف محمي مسبقاً أو كلمة فارغة: رسالة واضحة', () async {
      final enc = encryptPdf(await source(pages: 1), '1234');
      expect(() => encryptPdf(enc, '5678'), throwsA(isA<PdfCryptError>()));
      expect(() => encryptPdf(enc, ''), throwsA(isA<PdfCryptError>()));
      await expectLater(decryptPdf(await source(pages: 1), 'x'), throwsA(isA<PdfCryptError>().having((e) => e.message, 'm', 'الملف غير محمي بكلمة مرور')));
    });
  });

  group('طبقات فوق الصفحات', () {
    test('ترقيم: «صفحة 2 من 3» على الثانية، والنص الأصلي باقٍ', () async {
      final r = await addPageNumbers(await source(), const PageNumberSpec(), fonts);
      File('${out.path}/numbers.pdf').writeAsBytesSync(r);
      final t = await texts(r);
      for (var i = 0; i < 3; i++) {
        expect(t[i], contains('صفحة ${i + 1} من 3'), reason: 'صفحة ${i + 1}: ${t[i]}');
        expect(t[i], contains('تقرير الجرد الشهري ${i + 1}'));
      }
    });

    test('ترقيم بدون الغلاف ويبدأ من 5', () async {
      final r = await addPageNumbers(await source(), const PageNumberSpec(format: '{n}', start: 5, skipFirst: true, anchor: Anchor.topLeft), fonts);
      final t = await texts(r);
      expect(t[0], isNot(contains('5')));
      expect(t[1], contains('5'));
      expect(t[2], contains('6'));
    });

    test('رأس وتذييل مع المتغيرات', () async {
      final r = await addHeaderFooter(
          await source(), HeaderFooterSpec(headerRight: 'وزارة التجربة', footerLeft: '{name}', footerCenter: '{n} / {total}', fileName: 'Report', date: DateTime(2026, 12, 30)), fonts);
      final t = await texts(r);
      expect(t[1], contains('وزارة التجربة'));
      expect(t[1], matches(RegExp(r'2\s*/\s*3')));
      expect(t[2], contains('Report'));
    });

    test('علامة مائية نصية: وسط الصفحة يغمق، والنص الأصلي باقٍ', () async {
      final src = await source(pages: 2);
      final r = await addWatermark(src, const WatermarkSpec(text: 'سري للغاية', opacity: 0.5, color: 0xFF000000, pages: PageSelection.first()), fonts);
      File('${out.path}/watermark.pdf').writeAsBytesSync(r);
      final before = await renderPdfPages(src, dpi: 40), after = await renderPdfPages(r, dpi: 40);
      double dark(img.Image im) {
        var s = 0.0;
        for (var y = im.height * 2 ~/ 5; y < im.height * 3 ~/ 5; y++) {
          for (var x = im.width ~/ 4; x < im.width * 3 ~/ 4; x++) {
            s += 255 - im.getPixel(x, y).r;
          }
        }
        return s;
      }

      expect(dark(after[0]), greaterThan(dark(before[0]) + 2000), reason: 'العلامة ظاهرة في الأولى');
      expect(dark(after[1]), closeTo(dark(before[1]), 1), reason: 'الثانية بدون علامة');
      expect((await texts(r))[0], contains('تقرير الجرد الشهري 1'));
    });

    test('توقيع (صورة شفافة) في أسفل يسار الصفحة الأخيرة فقط', () async {
      final sig = img.Image(width: 200, height: 80, numChannels: 4);
      img.fillRect(sig, x1: 10, y1: 30, x2: 190, y2: 50, color: img.ColorRgba8(20, 40, 160, 255));
      final r = await addStamp(await source(), StampSpec(image: img.encodePng(sig), anchor: Anchor.bottomLeft, widthPct: 30), fonts);
      File('${out.path}/signed.pdf').writeAsBytesSync(r);
      final pages = await renderPdfPages(r, dpi: 40);
      bool blueIn(img.Image im, int x0, int y0, int x1, int y1) {
        for (var y = y0; y < y1; y++) {
          for (var x = x0; x < x1; x++) {
            final p = im.getPixel(x, y);
            if (p.b > 120 && p.r < 90) return true;
          }
        }
        return false;
      }

      final p = pages[2];
      expect(blueIn(p, 0, p.height * 3 ~/ 4, p.width ~/ 2, p.height), isTrue, reason: 'التوقيع أسفل اليسار');
      expect(blueIn(p, p.width ~/ 2, 0, p.width, p.height), isFalse, reason: 'لا شيء في النصف الأيمن');
      expect(blueIn(pages[0], 0, 0, pages[0].width, pages[0].height), isFalse, reason: 'الأولى بدون توقيع');
    });

    test('ملاحظة: تعليق PDF حقيقي (يُفحص بـ pypdf)', () async {
      final r = await addPdfNotes(await source(pages: 2), [const PdfNote(1, 50, 60, 'ملاحظة تجريبية للمراجعة')]);
      File('${out.path}/notes.pdf').writeAsBytesSync(r);
      expect(latin1.decode(r, allowInvalid: true), contains('/Annots'));
    });
  });

  group('الاستخراج والبحث', () {
    test('الصور المضمّنة بدقتها وألوانها، والمكرر مرة واحدة', () async {
      final a = img.Image(width: 90, height: 60)..clear(img.ColorRgb8(10, 180, 40));
      img.fillRect(a, x1: 0, y1: 0, x2: 30, y2: 60, color: img.ColorRgb8(250, 250, 0));
      final pdf = await source(pages: 2, image: img.encodePng(a));
      final raws = await pdfEmbeddedImages(pdf);
      expect(raws.length, 2, reason: 'صورة في كل صفحة');
      final u = uniqueImages(raws);
      expect(u.length, 1);
      final im = rawToImage(u.first);
      expect((im.width, im.height), (90, 60));
      final left = im.getPixel(5, 5), right = im.getPixel(70, 30);
      expect((left.r, left.g, left.b), (250, 250, 0));
      expect((right.r, right.g, right.b), (10, 180, 40));
    });

    test('البحث يتجاهل التشكيل والهمزات والأرقام العربية', () {
      final pages = ['السطر الأول\nتقرير الجرد الشهري', 'لا شيء هنا', 'إدارة المخازن رقم ١٢'];
      expect(normalizeForSearch('إِدارةٌ'), 'اداره');
      expect(searchPages(pages, 'ادارة').map((h) => h.page), [2]);
      expect(searchPages(pages, '12').single.page, 2);
      expect(searchPages(pages, 'الجرد').single.line, 1);
      expect(searchPages(pages, '   '), isEmpty);
    });

    test('أبعاد الصفحات وصور الصفحات', () async {
      final pdf = await source(pages: 2);
      final s = await pdfPageSizes(pdf);
      expect(s.length, 2);
      expect(s.first.$1, closeTo(PdfPageFormat.a4.width, 0.5));
      final r = await renderPdfPages(pdf, pages: [1], dpi: 72);
      expect(r.single.width, closeTo(PdfPageFormat.a4.width, 1));
    });
  });

  group('الممسوح ضوئياً', () {
    img.Image tilted(double deg) {
      final im = img.Image(width: 600, height: 800)..clear(img.ColorRgb8(235, 235, 230));
      final t = math.tan(deg * math.pi / 180);
      for (var y0 = 80; y0 < 700; y0 += 40) {
        for (var x = 50; x < 550; x++) {
          final y = (y0 + x * t).round();
          img.fillRect(im, x1: x, y1: y, x2: x, y2: y + 3, color: img.ColorRgb8(30, 30, 30));
        }
      }
      return im;
    }

    test('قياس الميلان وتصحيحه', () {
      for (final d in [3.0, -2.5, 0.0]) {
        final im = tilted(d);
        final a = estimateSkew(im);
        expect(a, closeTo(d, 0.3), reason: 'ميلان $d');
        expect(estimateSkew(rotateKeepSize(im, a)), closeTo(0, 0.3), reason: 'بعد التصحيح');
      }
    });

    test('التحسين: الخلفية الرمادية تبيضّ، والكتابة تبقى غامقة، والناتج PDF بنفس الأبعاد', () async {
      final (bytes, a) = await enhanceScanPage(tilted(2), look: ScanLook.gray);
      expect(a, closeTo(2, 0.3));
      final im = img.decodeImage(bytes)!;
      expect(im.getPixel(5, 5).r, greaterThan(245), reason: 'الخلفية');
      var darkest = 255;
      for (final p in im) {
        darkest = math.min(darkest, p.r.toInt());
      }
      expect(darkest, lessThan(40));
      final pdf = await pagesFromImages([bytes], [(PdfPageFormat.a4.width, PdfPageFormat.a4.height)]);
      expect((await pdfPageSizes(pdf)).single.$2, closeTo(PdfPageFormat.a4.height, 0.5));
    });
  });

  test('صورة الختم: الأبيض يصير شفافاً والحبر يبقى', () {
    final im = img.Image(width: 20, height: 20)..clear(img.ColorRgb8(255, 255, 255));
    im.setPixelRgb(10, 10, 160, 20, 20);
    final out = img.decodePng(whiteToTransparent(img.encodePng(im)))!;
    expect(out.getPixel(1, 1).a, 0);
    expect(out.getPixel(10, 10).a, 255);
    expect(out.getPixel(10, 10).r, 160);
  });

  test('تقسيم النص الطويل للتلخيص على حدود الأسطر', () {
    final text = List.generate(3000, (i) => 'سطر رقم $i فيه كلام').join('\n');
    final parts = chunkText(text, max: 10000);
    expect(parts.length, greaterThan(5));
    expect(parts.every((p) => p.length <= 10001), isTrue);
    expect(parts.join().replaceAll('\n', ''), text.replaceAll('\n', ''));
  });

  test('لام الألف: «الأول» و«الإدارة» و«الآن» و«لا» تُقرأ صحيحة، حتى بعد إزالة الحماية', () async {
    const lines = ['كشف المخازن الأول', 'الإدارة العامة الآن', 'لا إله إلا الله', 'ملاحظات الأقسام'];
    final d = pw.Document();
    d.addPage(pw.Page(
      theme: fonts.theme,
      build: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
        for (final l in lines) pw.Text(l, textDirection: pw.TextDirection.rtl, style: const pw.TextStyle(fontSize: 26)),
      ]),
    ));
    final src = await d.save();
    Future<String> read(String n, Uint8List b) async {
      final f = File('${out.path}/$n.pdf')..writeAsBytesSync(b);
      return (await pdfToText(f.path)).join('\n');
    }

    final a = await read('lamalef', src);
    final c = await read('lamalef_open', await decryptPdf(await encryptPdf(src, 'pw12'), 'pw12'));
    for (final l in lines) {
      expect(a, contains(l));
      expect(c, contains(l), reason: 'بعد إزالة الحماية');
    }
  });
}
