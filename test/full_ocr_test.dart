import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:nexa/core/archive/reader.dart';
import 'package:nexa/core/convert/full_ocr.dart';
import 'package:nexa/core/convert/pdf_builder.dart' show PdfFonts;
import 'package:nexa/core/pdf/pdf_pages.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart';

/// قارئ تجريبي: يقرأ الصفحة ناقصة، ثم الأسطر المنفردة.
class _Fake implements OcrEngine {
  final calls = <int>[];
  @override
  Future<OcrResult> recognize(Uint8List png, {int psm = 7, bool words = false}) async {
    calls.add(psm);
    if (psm == 4) return const OcrResult('السطر الثاني ضجيج', 80, [OcrWord('السطر', 700, 300, 800, 340, 90), OcrWord('الثاني', 600, 300, 690, 340, 91), OcrWord('ضجيج', 500, 300, 590, 340, 3)]);
    return const OcrResult('السطر الأول', 88);
  }
}

void main() {
  test('سطر أسقطه القارئ يُقرأ وحده ويعود إلى مكانه، والكلمات المعدومة الثقة تُحذف', () async {
    final page = img.Image(width: 1000, height: 1400)..clear(img.ColorRgb8(255, 255, 255));
    for (final y in [100, 300]) {
      img.fillRect(page, x1: 500, y1: y, x2: 800, y2: y + 40, color: img.ColorRgb8(0, 0, 0));
    }
    final e = _Fake();
    expect(await readWholePage(e, page), 'السطر الأول\nالسطر الثاني');
    expect(e.calls, [4, 13]);
  });

  test('قراءة حقيقية لصفحات قصيرة: لا يضيع أي سطر', () async {
    final w = Platform.isLinux ? await Process.run('which', ['tesseract']) : null;
    if (w == null || w.exitCode != 0) return;
    final engine = ProcessTesseract('${w.stdout}'.trim(), 'assets/tessdata');
    TestWidgetsFlutterBinding.ensureInitialized();
    await pdfrxInitialize();
    ByteData bd(String f) => ByteData.sublistView(File('assets/fonts/$f').readAsBytesSync());
    final fonts = PdfFonts(bd('NotoNaskhArabic-Regular.ttf'), bd('NotoNaskhArabic-Bold.ttf'));
    const pages = [
      ['ملحق صغير'],
      ['نهاية الملحق'],
      ['تقرير الجرد الشهري', 'عدد المواد في المخزن', 'توقيع أمين المخزن'],
    ];
    final d = pw.Document();
    for (final p in pages) {
      d.addPage(pw.Page(
        theme: fonts.theme,
        build: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
          for (final l in p) pw.Text(l, textDirection: pw.TextDirection.rtl, style: const pw.TextStyle(fontSize: 26)),
        ]),
      ));
    }
    final ims = await renderPdfPages(await d.save(), dpi: 300);
    for (var i = 0; i < pages.length; i++) {
      final t = await readWholePage(engine, ims[i]);
      // ignore: avoid_print
      print('OCR ${i + 1}: ${t.replaceAll('\n', ' / ')}');
      for (final l in pages[i]) {
        final words = l.split(' ');
        expect(words.where(t.contains).length, greaterThanOrEqualTo((words.length * 0.6).ceil()), reason: '«$l» في: $t');
      }
    }
  }, timeout: const Timeout(Duration(minutes: 3)));
}
