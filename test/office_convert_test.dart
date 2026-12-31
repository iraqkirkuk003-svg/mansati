import 'dart:io';
import 'dart:typed_data';

import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/convert/pdf_builder.dart' show orderForRtl;
import 'package:nexa/core/convert/office_convert.dart';
import 'package:nexa/core/tables/docx_builder.dart';
import 'package:nexa/core/ooxml/docx_parser.dart';
import 'package:nexa/core/ooxml/pptx_parser.dart';
import 'package:nexa/core/ooxml/spreadsheet.dart';
import 'package:nexa/core/tables/pptx_builder.dart';
import 'package:nexa/core/tables/table_source.dart';
import 'package:nexa/core/output_style.dart';
import 'package:nexa/core/checker/checker.dart' show matchKey;
import 'package:nexa/core/normalize.dart' show sameValue;
import 'package:nexa/core/tables/table_writer.dart' show encodeCsv;

Uint8List fx(String n) => File('test/fixtures/$n').readAsBytesSync();
final out = Directory('build/test_out')..createSync(recursive: true);
void save(String n, Uint8List b) => File('${out.path}/$n').writeAsBytesSync(b);

void main() {
  test('جدول PDF عربي: أول عمود يطلع باليمين، والصفوف تتساوى', () {
    final r = orderForRtl([
      ['ت', 'الرتبة', 'الاسم'],
      ['1', 'نقيب'],
    ]);
    expect(r[0], ['الاسم', 'الرتبة', 'ت']);
    expect(r[1], ['', 'نقيب', '1']);
    expect(orderForRtl([['a', 'b']])[0], ['a', 'b']);
  });

  test('بوربوينت: بناء + قراءة بقارئ نيكسا (نص وجداول عربية)', () {
    final rows = [
      ['ت', 'الاسم', 'الرتبة'],
      for (var i = 1; i <= 30; i++) ['$i', 'اسم رقم $i عبد الأمير', i.isEven ? 'نقيب' : 'عريف'],
    ];
    final slides = [PptSlide(title: 'كشف الموقف'), ...tableSlides('الكشف', rows)];
    expect(slides.length, 1 + 3, reason: '30 صف ÷ 14 = 3 شرائح');
    final b = buildPptx(slides);
    save('conv_table.pptx', b);
    final p = parsePptx(b);
    expect(p.slides.length, 4);
    expect(p.slides.first.plainText, contains('كشف الموقف'));
    final t = p.slides[1].items.whereType<SlideTable>().single;
    expect(t.rows.first, ['ت', 'الاسم', 'الرتبة']);
    expect(t.rows[1], ['1', 'اسم رقم 1 عبد الأمير', 'عريف']);
    final all = [for (final s in p.slides.skip(1)) s.items.whereType<SlideTable>().single.rows];
    expect(all.every((r) => r.first.join() == 'تالاسمالرتبة' && r.length <= 15), isTrue, reason: 'العناوين تتكرر');
    expect(all.fold(0, (a, r) => a + r.length - 1), 30);
    // رموز خاصة ما تخرب الملف
    final tricky = buildPptx([PptSlide(title: 'A & B <C> "D"', lines: ['سطر\u0001 فيه رمز تحكم'])]);
    expect(parsePptx(tricky).slides.single.plainText, contains('A & B <C> "D"'));
    save('conv_tricky.pptx', tricky);
  });

  test('إكسل ← وورد وبوربوينت (xlsx و xls)', () {
    for (final n in ['sample.xlsx', 'legacy.xls', 'ref.xlsx']) {
      final t = spreadsheetTables(fx(n));
      expect(t, isNotEmpty, reason: n);
      final d = tablesToDocx(n, t);
      save('conv_$n.docx', d);
      final tables = docxTables(d);
      expect(tables.length, t.length, reason: 'جدول لكل ورقة $n');
      expect(tables.first.rows.first, t.first.$2.first);
      final p = tablesToPptx(n, t);
      save('conv_$n.pptx', p);
      final slides = parsePptx(p).slides;
      expect(slides.expand((s) => s.items.whereType<SlideTable>()), isNotEmpty);
    }
  });

  test('وورد ← إكسل وبوربوينت', () {
    final t = docxToTables(fx('target.docx'));
    expect(t, isNotEmpty);
    final x = tablesToXlsx(t);
    save('conv_word.xlsx', x);
    final wb = parseSpreadsheet(x);
    expect(wb.sheets.first.rows.first, t.first.$2.first);
    // وورد بلا جداول: الفقرات صفوف
    final noTables = docxToTables(fx('rtl.docx'));
    expect(noTables.single.$1, anyOf('النص', startsWith('جدول')));
    final p = docxToPptx('تجربة', fx('target.docx'));
    save('conv_word.pptx', p);
    expect(parsePptx(p).slides.expand((s) => s.items.whereType<SlideTable>()), isNotEmpty);
    save('conv_sample_word.pptx', docxToPptx('sample', fx('sample.docx')));
  });

  test('بوربوينت ← وورد وإكسل', () {
    final pres = parsePptx(fx('sample.pptx'));
    final d = pptxToDocx('عرض', pres);
    save('conv_ppt.docx', d);
    expect(parseDocx(d).plainText, contains('شريحة 1'));
    final x = tablesToXlsx(pptxToTables(pres));
    save('conv_ppt.xlsx', x);
    final wb = parseSpreadsheet(x);
    expect(wb.sheets.first.rows.first, ['الشريحة', 'العنوان', 'النص']);
    expect(wb.sheets.first.rows.length, pres.slides.length + 1);
  });

  test('نص و PDF ← وورد وإكسل وبوربوينت', () {
    expect(splitColumns('الاسم\tالرتبة\tالرقم'), ['الاسم', 'الرتبة', 'الرقم']);
    expect(splitColumns('حمزة عطية   نقيب   199012345678'), ['حمزة عطية', 'نقيب', '199012345678']);
    expect(splitColumns('a | b | c'), ['a', 'b', 'c']);
    final pages = ['الصفحة الأولى\nسطر ثاني', 'الصفحة الثانية'];
    final d = pagesToDocx('', pages);
    save('conv_pages.docx', d);
    expect(parseDocx(d).plainText, allOf(contains('صفحة 2'), contains('سطر ثاني')));
    save('conv_pages.pptx', pagesToPptx('ملف', pages));
    save('conv_lines.xlsx', tablesToXlsx([('نص', linesToRows(['أ  ب', 'ج\tد']))]));
    // ملف بوربوينت سليم كحزمة
    final z = ZipDecoder().decodeBytes(linesToPptx('عنوان', ['سطر']));
    expect(z.find('ppt/presentation.xml'), isNotNull);
    expect(z.find('ppt/theme/theme1.xml'), isNotNull);
  });

  test('الأرقام ١٢٣ واتجاه من اليمين لليسار بكل الملفات', () {
    OutputStyle.arabicDigits = true;
    addTearDown(() => OutputStyle.arabicDigits = false);
    expect(outDigits('الراتب 1250000.5 بتاريخ 2026-12-10'), 'الراتب ١٢٥٠٠٠٠٫٥ بتاريخ ٢٠٢٦-١٢-١٠');
    expect(outDigits('v1.2 ok.'), 'v١٫٢ ok.');
    final rows = [
      ['الاسم', 'الرقم الإحصائي', 'الراتب'],
      ['حمزة عطية', '81158813', '850000'],
    ];
    // وورد
    final d = tablesToDocx('كشف 2026', [('كشف', rows)]);
    final docXml = utf8.decode(ZipDecoder().decodeBytes(d).find('word/document.xml')!.readBytes()!);
    expect(docXml, contains('٨١١٥٨٨١٣'));
    expect(docXml, isNot(contains('81158813')));
    expect(docXml, contains('<w:bidiVisual/>'), reason: 'الجدول من اليمين');
    expect(docXml, contains('<w:bidi/>'), reason: 'الصفحة من اليمين');
    // إكسل
    final x = tablesToXlsx([('كشف', rows)]);
    final z = ZipDecoder().decodeBytes(x);
    final sheet = utf8.decode(z.find('xl/worksheets/sheet1.xml')!.readBytes()!);
    expect(sheet, contains('٨٥٠٠٠٠'));
    expect(sheet, contains('rightToLeft="1"'));
    // بوربوينت
    final p = buildPptx(tableSlides('كشف', rows));
    final slide = utf8.decode(ZipDecoder().decodeBytes(p).find('ppt/slides/slide1.xml')!.readBytes()!);
    expect(slide, contains('٨١١٥٨٨١٣'));
    expect(slide, contains('rtl="1"'));
    // CSV
    expect(utf8.decode(encodeCsv(rows)), contains('٨١١٥٨٨١٣'));
    // ملف طالع بأرقام عربية يرجع ينقرا ويتطابق عادي بالتدقيق
    expect(matchKey('stat', '٨١١٥٨٨١٣'), '81158813');
    expect(sameValue('١٢٥٠٠٠٠٫٥', '1250000.5'), isTrue);
    Directory('build/test_out').createSync(recursive: true);
    File('build/test_out/arabic_digits.docx').writeAsBytesSync(d);
    File('build/test_out/arabic_digits.xlsx').writeAsBytesSync(x);
    File('build/test_out/arabic_digits.pptx').writeAsBytesSync(p);
  });

  test('نص الذكاء بجدول | يصير جدول وورد حقيقي والنص قبله وبعده يبقى بمكانه', () {
    const text = 'وزارة الدفاع / مديرية الحسابات\n'
        '```\n'
        '| ت | الاسم الكامل | الرتبة |\n'
        '| :--- | :--- | :--- |\n'
        '| ١ | احمد عطيه جبار مطرك الدراجي | ن ض/٦ |\n'
        '|  | المجموع |  |\n'
        '```\n'
        'ملاحظة: يرجى التدقيق\n'
        'المحاسب';
    final s = aiTextToSections(text, heading: 'صفحة 1');
    expect(s.length, 3);
    expect(s[0].heading, 'صفحة 1');
    expect(s[0].paragraphs, ['وزارة الدفاع / مديرية الحسابات']);
    expect(s[1].table, [
      ['ت', 'الاسم الكامل', 'الرتبة'],
      ['١', 'احمد عطيه جبار مطرك الدراجي', 'ن ض/٦'],
      ['', 'المجموع', ''],
    ]);
    expect(s[2].paragraphs, ['ملاحظة: يرجى التدقيق', 'المحاسب']);
    // الوورد الناتج بيه جدول فعلي
    final d = parseDocx(buildDocx(sections: s));
    expect(d.plainText, contains('احمد عطيه جبار مطرك الدراجي'));
  });
}
