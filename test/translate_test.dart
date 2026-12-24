import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/ooxml/docx_parser.dart';
import 'package:nexa/core/ooxml/package.dart';
import 'package:nexa/core/ooxml/pptx_parser.dart';
import 'package:nexa/core/ooxml/spreadsheet.dart';
import 'package:nexa/core/translate/doc_translate.dart';
import 'package:nexa/core/translate/pdf_translate.dart';

Uint8List fx(String n) => File('test/fixtures/$n').readAsBytesSync();

/// مترجم وهمي للاختبار: يحط علامة قبل كل سطر بيه حروف.
Future<List<String>> fake(List<String> lines) async => [for (final l in lines) needsTranslation(l) ? 'ت:$l' : l];

Set<String> media(Uint8List b) => {
      for (final f in ZipDecoder().decodeBytes(b).files)
        if (f.name.contains('media/')) '${f.name}:${f.size}',
    };

void main() {
  final out = Directory('build/test_out')..createSync(recursive: true);

  test('وورد إنجليزي ← عربي: الفقرات والجدول والهيدر تترجم، الصورة والخط العريض يبقون، الاتجاه يصير يمين', () async {
    final src = fx('en_report.docx');
    final res = await translateDocx(src, fake, toArabic: true);
    File('${out.path}/en_report_translated.docx').writeAsBytesSync(res);
    expect(media(res), media(src), reason: 'الصور تبقى نفسها');
    final d = parseDocx(res);
    expect(d.plainText, contains('ت:Monthly Personnel Report'));
    expect(d.plainText, contains('ت:This report summarizes the leave schedule for the headquarters company during December.'));
    expect(d.plainText, contains('ت:Captain'));
    expect(d.plainText, isNot(contains('ت:1')), reason: 'الأرقام وحدها ما تترجم');
    final xml = OoxmlPackage(res).xml('word/document.xml')!.toXmlString();
    expect(xml.contains('<w:bidi/>'), isTrue);
    expect(xml.contains('<w:bidiVisual/>'), isTrue);
    expect(xml.contains('<w:b/>'), isTrue, reason: 'الخط العريض باقي');
    final header = OoxmlPackage(res).xml('word/header1.xml')!.toXmlString();
    expect(header, contains('ت:Company Monthly Report'));
  });

  test('وورد عربي ← إنجليزي: الاتجاه يرجع يسار', () async {
    final res = await translateDocx(fx('rtl.docx'), fake, toArabic: false);
    final xml = OoxmlPackage(res).xml('word/document.xml')!.toXmlString();
    expect(xml.contains('<w:bidi/>'), isFalse);
    expect(parseDocx(res).plainText, contains('ت:'));
  });

  test('إكسل: النصوص تترجم، الأرقام تبقى، والورقة تنقلب', () async {
    final src = fx('target.xlsx');
    final before = parseSpreadsheet(src).sheets.first.rows;
    final res = await translateXlsx(src, fake, toArabic: false);
    File('${out.path}/target_translated.xlsx').writeAsBytesSync(res);
    final after = parseSpreadsheet(res).sheets.first.rows;
    for (var r = 0; r < before.length; r++) {
      for (var c = 0; c < before[r].length; c++) {
        final v = before[r][c];
        expect(after[r][c], needsTranslation(v) ? 'ت:$v' : v);
      }
    }
    expect(OoxmlPackage(res).xml('xl/worksheets/sheet1.xml')!.toXmlString().contains('rightToLeft'), isFalse);
  });

  test('إكسل قديم xls: يترجم بنفس الملف ويبقى xls', () async {
    final src = fx('formatted.xls');
    final res = await translateXls(src, fake, toArabic: true);
    expect(isLegacyXls(res), isTrue);
    File('${out.path}/formatted.xls__translated.xls').writeAsBytesSync(res);
    final a = parseSpreadsheet(src).sheets.first.rows, b = parseSpreadsheet(res).sheets.first.rows;
    expect(b[2][3], 'ت:${a[2][3]}');
    expect(b[2][2], a[2][2], reason: 'الرقم الإحصائي يبقى');
  });

  test('بوربوينت: الشرائح تترجم والصورة تبقى', () async {
    final src = fx('en_slides.pptx');
    final res = await translatePptx(src, fake, toArabic: true);
    File('${out.path}/en_slides_translated.pptx').writeAsBytesSync(res);
    expect(media(res), media(src));
    final t = parsePptx(res).slides.map((s) => s.plainText).join('\n');
    expect(t, contains('ت:Training Plan'));
    expect(t, contains('ت:Week one: weapons safety'));
  });

  test('PDF: تجميع الحروف لأسطر، والفصل عند فراغ كبير', () {
    // "Name   Ali" بخليتين جدول (فراغ كبير) ثم سطر ثاني
    final text = 'Name Ali\nRank';
    final rects = <(double, double, double, double)>[
      for (var i = 0; i < 4; i++) (10.0 + i * 6, 110, 16.0 + i * 6, 100), // Name
      (34, 110, 36, 100), // مسافة
      for (var i = 0; i < 3; i++) (120.0 + i * 6, 110, 126.0 + i * 6, 100), // Ali (بعيدة)
      (0, 0, 0, 0), // \n
      for (var i = 0; i < 4; i++) (10.0 + i * 6, 90, 16.0 + i * 6, 80),
    ];
    final lines = linesFromText(text, rects);
    expect(lines.map((l) => l.text), ['Name', 'Ali', 'Rank']);
    expect(lines.first.left, 10);
    expect(lines.first.top, 110);
  });

  test('PDF عربي: الأشكال المتصلة ترجع حروف، والترتيب المرئي يرجع منطقي', () {
    expect(fromPresentationForms('ﻣﺮﺎﺘﺐ'), 'مراتب');
    expect(visualToLogical('بتارم 315'), '315 مراتب');
  });

  test('حقول القوالب والروابط ما تترجم', () {
    final (t, kept) = maskPlaceholders('الاسم: {{الاسم الكامل}} راجع https://x.com/a');
    expect(t, 'الاسم: [[0]] راجع [[1]]');
    expect(unmaskPlaceholders('Name: [[0]] see [[ 1 ]]', kept), 'Name: {{الاسم الكامل}} see https://x.com/a');
  });

  test('الاتجاه التلقائي', () {
    expect(guessToArabic(['Monthly report']), isTrue);
    expect(guessToArabic(['تقرير شهري']), isFalse);
  });

  test('الكلمات الكبيرة على الرسمة (DATA، READ) تترجم، والاختصار الحقيقي (AI) يبقى', () {
    final p = translatePrompt(['DATA', 'AI', 'READ'], true);
    expect(p, contains('are NOT acronyms: translate them'));
    expect(p, contains('AI, PDF, USB'));
    expect(p, contains('["DATA","AI","READ"]'));
  });

  test('الترجمة للعربي: الأرقام هندية، والملاصقة لإنجليزي والرموز المحمية تبقى', () {
    expect(arabicIndicDigits('1. ضع هدفاً • 3 صفحات • 2026/12/24'), '١. ضع هدفاً • ٣ صفحات • ٢٠٢٦/١٢/٢٤');
    expect(arabicIndicDigits('فيروس COVID-19 وطباعة 3D على ورق A4'), 'فيروس COVID-19 وطباعة 3D على ورق A4');
    expect(arabicIndicDigits('راجع [[0]] و[[12]]'), 'راجع [[0]] و[[12]]');
    expect(arabicIndicDigits('3.5 كغم'), '٣.٥ كغم');
  });
}
