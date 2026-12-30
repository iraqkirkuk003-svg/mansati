import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/convert/pdf_builder.dart' show PdfFonts;
import 'package:nexa/core/ooxml/spreadsheet.dart' show parseSpreadsheet;
import 'package:nexa/core/ooxml/xlsx_parser.dart' show XlsxSheet, XlsxWorkbook;
import 'package:nexa/core/pdf/pdf_edit.dart';
import 'package:nexa/core/pdf/pdf_geometry.dart';
import 'package:nexa/core/print/print_layout.dart';
import 'package:pdf/pdf.dart' show PdfPageFormat;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart';

/// الطباعة: الصفحات المختارة، حجم الورق والاتجاه والهوامش، النسخ، والأبيض والأسود، على ملفات حقيقية.
/// النواتج في build/test_out/print وتُفحص بعدها بـ pypdf (مقاسات الأوراق، والنص ومكانه داخل الهوامش).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PdfFonts fonts;
  final out = Directory('build/test_out/print')..createSync(recursive: true);
  final expect_ = <String, Object>{};

  setUpAll(() async {
    await pdfrxInitialize();
    ByteData bd(String f) => ByteData.sublistView(File('assets/fonts/$f').readAsBytesSync());
    fonts = PdfFonts(bd('NotoNaskhArabic-Regular.ttf'), bd('NotoNaskhArabic-Bold.ttf'));
  });
  tearDownAll(() => File('${out.path}/expected.json').writeAsStringSync(const JsonEncoder.withIndent(' ').convert(expect_)));

  // صفحة A4 عمودية، وA4 أفقية، وA5: كل صفحة عليها رقمها
  Future<Uint8List> source() {
    final d = pw.Document();
    for (final (i, f) in [(1, PdfPageFormat.a4), (2, PdfPageFormat.a4.landscape), (3, PdfPageFormat.a5)]) {
      d.addPage(pw.Page(
        pageFormat: f,
        margin: const pw.EdgeInsets.all(20),
        build: (_) => pw.Container(
          decoration: pw.BoxDecoration(border: pw.Border.all(width: 2)),
          child: pw.Center(child: pw.Text('PAGE-$i', style: const pw.TextStyle(fontSize: 30))),
        ),
      ));
    }
    return d.save();
  }

  Future<List<(double, double, String)>> read(Uint8List b) async {
    final doc = await PdfDocument.openData(b, sourceName: 'chk');
    try {
      return [for (var i = 0; i < doc.pages.length; i++) (doc.pages[i].width, doc.pages[i].height, (await loadTextBlocks(doc, i)).blocks.map((x) => x.text).join(' '))];
    } finally {
      await doc.dispose();
    }
  }

  test('مصفوفة الوضع على الورق: الزوايا تقع داخل الهوامش وبالوسط، لكل تدوير', () {
    const paperW = 595.0, paperH = 842.0, m = 36.0;
    for (var rot = 0; rot < 4; rot++) {
      final g = PageGeom(left: 10, bottom: 20, width: 400, height: 600, rotation: rot);
      final t = fitPageMatrix(g, paperW, paperH, m);
      (double, double) ap(double x, double y) => (t[0] * x + t[2] * y + t[4], t[1] * x + t[3] * y + t[5]);
      final pts = [ap(10, 20), ap(410, 20), ap(10, 620), ap(410, 620)];
      final xs = pts.map((p) => p.$1), ys = pts.map((p) => p.$2);
      final minX = xs.reduce((a, b) => a < b ? a : b), maxX = xs.reduce((a, b) => a > b ? a : b);
      final minY = ys.reduce((a, b) => a < b ? a : b), maxY = ys.reduce((a, b) => a > b ? a : b);
      expect(minX >= m - 1e-6 && maxX <= paperW - m + 1e-6 && minY >= m - 1e-6 && maxY <= paperH - m + 1e-6, isTrue, reason: 'تدوير $rot');
      expect(((minX + maxX) / 2 - paperW / 2).abs() < 1e-6 && ((minY + maxY) / 2 - paperH / 2).abs() < 1e-6, isTrue, reason: 'بالوسط $rot');
      // يملأ أحد البعدين
      expect((maxX - minX - (paperW - 2 * m)).abs() < 1e-6 || (maxY - minY - (paperH - 2 * m)).abs() < 1e-6, isTrue);
      // أعلى الصفحة كما تُعرض يبقى بالأعلى: زاوية العرض العليا اليسرى ← أعلى يسار الورقة
      final (tx, ty) = g.toPage(0, 0);
      final top = ap(tx, ty);
      expect(top.$1 < paperW / 2 && top.$2 > paperH / 2, isTrue, reason: 'الاتجاه $rot');
    }
    final inv = invertMatrix([2, 0, 0, 3, 5, 7]);
    expect(mulMatrix([2, 0, 0, 3, 5, 7], inv).map((x) => x.toStringAsFixed(9)), ['1.000000000', '0.000000000', '0.000000000', '1.000000000', '0.000000000', '0.000000000']);
  });

  test('خطة الأوراق: الاتجاه التلقائي والإجباري، والنسخ مرتبة', () {
    const sizes = [(595.0, 842.0), (842.0, 595.0)];
    final a = printPlan(sizes, const PrintSpec(paper: PaperSize.a5, copies: 2));
    expect(a.map((p) => p.page), [0, 1, 0, 1]);
    expect(a[0].width < a[0].height, isTrue);
    expect(a[1].width > a[1].height, isTrue, reason: 'الأفقية تبقى أفقية تلقائياً');
    final b = printPlan(sizes, const PrintSpec(pages: [1], orient: PrintOrient.portrait, margin: PrintMargin.normal));
    expect((b.single.width, b.single.height), (595.0, 842.0), reason: 'كما هي لكن عمودي');
    expect(b.single.margin, closeTo(36, 0.01));
  });

  test('الطباعة على ملف حقيقي: صفحات مختارة، A4 بهوامش، نسختان، والنص يبقى نصاً', () async {
    final src = await source();
    File('${out.path}/source.pdf').writeAsBytesSync(src);
    // كما هي: صفحتان فقط بنفس المقاس
    final picked = await layoutForPrint(src, const PrintSpec(pages: [2, 0]));
    final rp = await read(picked);
    expect(rp.map((x) => x.$3.trim()), ['PAGE-3', 'PAGE-1']);
    expect(rp.first.$1, closeTo(PdfPageFormat.a5.width, 0.5));
    // A4 بهوامش عادية ونسختين
    final a4 = await layoutForPrint(src, const PrintSpec(pages: [0, 1, 2], paper: PaperSize.a4, margin: PrintMargin.normal, copies: 2));
    File('${out.path}/a4_margins_2copies.pdf').writeAsBytesSync(a4);
    final ra = await read(a4);
    expect(ra.length, 6);
    expect(ra.map((x) => x.$3.trim()), ['PAGE-1', 'PAGE-2', 'PAGE-3', 'PAGE-1', 'PAGE-2', 'PAGE-3']);
    expect(ra[0].$1, closeTo(595.3, 0.6));
    expect(ra[0].$2, closeTo(841.9, 0.6));
    expect(ra[1].$1 > ra[1].$2, isTrue, reason: 'الصفحة الأفقية على A4 أفقية');
    expect_['a4_margins_2copies.pdf'] = {
      'pages': 6,
      'texts': ['PAGE-1', 'PAGE-2', 'PAGE-3', 'PAGE-1', 'PAGE-2', 'PAGE-3'],
      'sizes': [for (final r in ra) [r.$1, r.$2]],
      'margin': 36,
    };
    // A3 أفقي بالإجبار
    final a3 = await layoutForPrint(src, const PrintSpec(pages: [2], paper: PaperSize.a3, orient: PrintOrient.landscape));
    File('${out.path}/a3_landscape.pdf').writeAsBytesSync(a3);
    final r3 = await read(a3);
    expect(r3.single.$1, closeTo(1190.6, 0.8));
    expect(r3.single.$3.trim(), 'PAGE-3');
    expect_['a3_landscape.pdf'] = {'pages': 1, 'texts': ['PAGE-3'], 'sizes': [[r3.single.$1, r3.single.$2]], 'margin': 0};
    // أبيض وأسود: صور رمادية بنفس عدد الصفحات
    final gray = await layoutForPrint(src, const PrintSpec(gray: true), grayDpi: 60);
    File('${out.path}/gray.pdf').writeAsBytesSync(gray);
    final rg = await read(gray);
    expect(rg.length, 3);
    expect(rg.every((x) => x.$3.trim().isEmpty), isTrue, reason: 'صور');
    expect(() => layoutForPrint(src, const PrintSpec(pages: [5])), throwsA(isA<RangeError>()));
  });

  test('إكسل: أوراق محددة ونطاق خلايا', () async {
    final wb = parseSpreadsheet(File('test/fixtures/excel_ops.xlsx').readAsBytesSync());
    final all = excelPrintTables(wb);
    expect(all.map((t) => t.$1), ['الموظفين', 'الفرع الثاني']);
    final part = excelPrintTables(wb, sheets: const [0], range: 'a2:c4');
    expect(part.single.$2, [
      ['الاسم', 'القسم', 'الراتب'],
      ['أحمد علي', 'المالية', '900'],
      ['سارة حسن', 'الإدارة', '1200'],
    ]);
    expect(() => excelPrintTables(wb, range: 'رواتب'), throwsFormatException);
    expect(() => excelPrintTables(XlsxWorkbook([XlsxSheet(name: 'x', rows: const [['', '']])])), throwsFormatException);
    final pdf = await excelPrintPdf(wb, fonts, sheets: const [0], range: 'A2:C4');
    File('${out.path}/excel_range.pdf').writeAsBytesSync(pdf);
    expect((await read(pdf)).length, 1);
    final sel = await selectionPrintPdf('النص المحدد للطباعة', fonts);
    File('${out.path}/selection.pdf').writeAsBytesSync(sel);
    expect(() => selectionPrintPdf('  ', fonts), throwsFormatException);
  });
}
