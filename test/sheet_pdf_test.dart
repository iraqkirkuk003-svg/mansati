import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/draw/pdf_text.dart';
import 'package:nexa/core/excel/sheet_objects.dart';
import 'package:nexa/core/excel/sheet_pdf.dart';
import 'package:nexa/core/draw/chart_draw.dart';
import 'package:nexa/core/excel/xlsx_pkg.dart';

/// طباعة إكسل بشكله: الملف نفسه يُرسم بـ LibreOffice للمقارنة بالعين (ci/tools/make_look_fixture.py).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Future<PdfFontBytes> fonts() async => (
        regular: await rootBundle.load('assets/fonts/NexaSheet-Regular.ttf'),
        bold: await rootBundle.load('assets/fonts/NexaSheet-Bold.ttf'),
        fallback: await rootBundle.load('assets/fonts/NotoNaskhArabic-Regular.ttf'),
        fallbackBold: await rootBundle.load('assets/fonts/NotoNaskhArabic-Bold.ttf'),
      );
  int pages(Uint8List b) => RegExp(r'/Type\s*/Page\b(?!s)').allMatches(String.fromCharCodes(b)).length;

  test('كل الأوراق، نطاق، ورقة واحدة، وملفات أخرى', () async {
    final f = await fonts();
    final out = Directory('build/test_out/responsive')..createSync(recursive: true);
    Future<Uint8List> run(String file, {List<int>? sheets, String? range, bool ar = false}) async => sheetsToPdf((bytes: File('test/fixtures/$file').readAsBytesSync(), fonts: f, sheets: sheets, range: range, arabicDigits: ar));
    final all = await run('sheet_look.xlsx');
    File('${out.path}/sheet_look.pdf').writeAsBytesSync(all);
    expect(pages(all), greaterThanOrEqualTo(6));
    final part = await run('sheet_look.xlsx', sheets: const [0], range: 'A4:G9', ar: true);
    File('${out.path}/sheet_part.pdf').writeAsBytesSync(part);
    expect(pages(part), 1);
    for (final n in ['excel_ops.xlsx', 'formulas.xlsx']) {
      File('${out.path}/sheet_$n.pdf').writeAsBytesSync(await run(n));
    }
    expect(() => run('sheet_look.xlsx', range: 'رواتب'), throwsFormatException);
  });

  test('قراءة الصور والرسوم من الورقة', () {
    final p = XlsxPkg(File('test/fixtures/sheet_look.xlsx').readAsBytesSync());
    final a = sheetObjects(p.sheet(0));
    expect(a.where((o) => o.image != null).length, 1);
    final c = a.firstWhere((o) => o.chart != null).chart!;
    expect((c.type, c.title, c.cats.first, c.series.first.values.length), (ChartType.column, 'الرواتب حسب الموظف', 'سعد حسن علي', 10));
    final g = [for (final o in sheetObjects(p.sheet(2))) o.chart!.type];
    expect(g, [ChartType.line, ChartType.pie, ChartType.stacked, ChartType.bar, ChartType.area, ChartType.doughnut]);
  });

  test('رأس الصفحة: الأقسام الثلاثة', () {
    expect(headerParts('&Lأ&Cب &P&Rج'), [(-1, 'أ'), (0, 'ب &P'), (1, 'ج')]);
    expect(headerParts('نص'), [(0, 'نص')]);
  });
}
