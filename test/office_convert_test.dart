import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mansati/core/convert/office_convert.dart';
import 'package:mansati/core/ooxml/docx_parser.dart';
import 'package:mansati/core/ooxml/pptx_parser.dart';
import 'package:mansati/core/ooxml/spreadsheet.dart';
import 'package:mansati/core/tables/pptx_builder.dart';
import 'package:mansati/core/tables/table_source.dart';

Uint8List fx(String n) => File('test/fixtures/$n').readAsBytesSync();
final out = Directory('build/test_out')..createSync(recursive: true);
void save(String n, Uint8List b) => File('${out.path}/$n').writeAsBytesSync(b);

void main() {
  test('بوربوينت: بناء + قراءة بقارئ منصتي (نص وجداول عربية)', () {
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
    expect(p.slides[3].items.whereType<SlideTable>().single.rows.length, 1 + 2, reason: 'العناوين تتكرر');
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
}
