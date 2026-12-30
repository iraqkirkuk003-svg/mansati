import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/draw/bidi_line.dart';
import 'package:nexa/core/draw/pdf_text.dart';
import 'package:nexa/core/word/docx_pkg.dart';
import 'package:nexa/core/word/word_pdf.dart';

/// طباعة وورد بصفحاته: الملف نفسه يُرسم بـ LibreOffice للمقارنة بالعين (ci/tools/make_word_look_fixture.py).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Future<PdfFontBytes> fonts() async => (
        regular: await rootBundle.load('assets/fonts/NexaSheet-Regular.ttf'),
        bold: await rootBundle.load('assets/fonts/NexaSheet-Bold.ttf'),
        fallback: await rootBundle.load('assets/fonts/NotoNaskhArabic-Regular.ttf'),
        fallbackBold: await rootBundle.load('assets/fonts/NotoNaskhArabic-Bold.ttf'),
      );

  String order(String s, {bool rtl = true}) => [for (final r in bidiRuns(s, rtl: rtl)) r.rtl ? String.fromCharCodes(s.substring(r.start, r.end).codeUnits.reversed) : s.substring(r.start, r.end)].join();

  test('ترتيب السطر المختلط كما يظهر بالعين', () {
    expect(order('سعر 45% من'), 'نم %45 رعس', reason: 'العلامة بعد رقم في سياق عربي تظهر يساره، كما في وورد');
    expect(order('كلمة Excel 2026 هنا'), 'انه Excel 2026 ةملك');
    expect(order('تاريخ 31/12/2026 تم'), 'مت 31/12/2026 خيرات');
    expect(order('Total علي 5 end', rtl: false), 'Total 5 يلع end');
    expect(order('abc', rtl: true), 'abc');
    expect(order('مبلغ 1,250.75'), '1,250.75 غلبم');
  });

  test('وورد بصفحاته: شكل كامل وملفات أخرى', () async {
    final f = await fonts();
    final out = Directory('build/test_out/responsive')..createSync(recursive: true);
    Future<WordPdfResult> run(String file) async {
      final r = await wordToPdf((bytes: File('test/fixtures/$file').readAsBytesSync(), fonts: f, arabicDigits: false));
      File('${out.path}/w_${file.replaceAll('.docx', '')}.pdf').writeAsBytesSync(r.pdf);
      expect(RegExp(r'/Type\s*/Page\b(?!s)').allMatches(String.fromCharCodes(r.pdf)).length, r.pages, reason: file);
      return r;
    }

    final r = await run('word_look.docx');
    expect(r.pages, inInclusiveRange(4, 6));
    expect(r.blockPages.first, 1);
    expect(r.blockPages.last, r.pages);
    for (final n in ['word_real.docx', 'rtl.docx', 'sample.docx', 'table_rtl.docx', 'target.docx', 'en_report.docx', 'matrix_source.docx', 'review_target_merged.docx', 'template.docx']) {
      await run(n);
    }
  });

  test('مستند كبير: 3000 فقرة بوقت معقول', () async {
    final f = await fonts();
    final src = File('test/fixtures/word_look.docx').readAsBytesSync();
    final big = bigWord(src, 3000);
    final sw = Stopwatch()..start();
    final r = await wordToPdf((bytes: big, fonts: f, arabicDigits: true));
    debugPrint('3000 فقرة: ${r.pages} صفحة، ${sw.elapsedMilliseconds} مللي ثانية، ${r.pdf.length ~/ 1024} KB');
    expect(r.pages, greaterThan(60));
    expect(sw.elapsedMilliseconds, lessThan(25000));
  }, timeout: const Timeout(Duration(minutes: 3)));
}

/// يكرر فقرات المستند حتى يصير فيه [n] فقرة.
Uint8List bigWord(Uint8List src, int n) {
  final p = DocxPkg(src);
  final paras = [for (final e in p.body.childElements) if (e.localName == 'p' && child(child(e, 'pPr') ?? e, 'sectPr') == null && elems(e, 'drawing').isEmpty) e].take(8).toList();
  for (var i = 0; i < n; i++) {
    p.body.children.insert(0, paras[i % paras.length].copy());
  }
  return p.save();
}
