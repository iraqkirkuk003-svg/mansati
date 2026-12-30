import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:pdf/pdf.dart' show PdfPageFormat;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart';

import '../convert/pdf_builder.dart' show PdfFonts, tablesToPdf, textToPdf;
import '../excel/formula_refs.dart' show parseRange;
import '../ooxml/xlsx_parser.dart' show XlsxWorkbook;
import '../pdf/pdf_edit.dart' show imposePages, pickPages;

/// إعدادات الطباعة: أي الصفحات، حجم الورق واتجاهه، الهوامش، الألوان، وعدد النسخ.

enum PaperSize {
  asIs('كما هي', 0, 0),
  a3('A3', 297, 420),
  a4('A4', 210, 297),
  a5('A5', 148, 210),
  letter('Letter', 215.9, 279.4),
  legal('Legal', 215.9, 355.6);

  const PaperSize(this.label, this.wMm, this.hMm);
  final String label;
  final double wMm, hMm;
}

enum PrintOrient {
  auto('تلقائي'),
  portrait('عمودي'),
  landscape('أفقي');

  const PrintOrient(this.label);
  final String label;
}

enum PrintMargin {
  none('بدون', 0),
  narrow('ضيقة', 6),
  normal('عادية', 12.7),
  wide('واسعة', 25.4);

  const PrintMargin(this.label, this.mm);
  final String label;
  final double mm;
}

const double mmToPt = 72 / 25.4;

class PrintSpec {
  const PrintSpec({this.pages, this.paper = PaperSize.asIs, this.orient = PrintOrient.auto, this.margin = PrintMargin.none, this.gray = false, this.copies = 1});

  /// أرقام الصفحات من 0 بالترتيب المطلوب. null = كل الصفحات.
  final List<int>? pages;
  final PaperSize paper;
  final PrintOrient orient;
  final PrintMargin margin;
  final bool gray;
  final int copies;

  /// لا يحتاج إعادة ترتيب الصفحات على ورق جديد.
  bool get keepsLayout => paper == PaperSize.asIs && margin == PrintMargin.none && orient == PrintOrient.auto;
}

/// خطة الأوراق: لكل ورقة ناتجة (صفحة الأصل، عرض الورقة، ارتفاعها، الهامش) بالنقاط.
/// [sizes] أبعاد صفحات الأصل كما تُعرض. النسخ مرتبة (1، 2، 3، 1، 2، 3).
List<({int page, double width, double height, double margin})> printPlan(List<(double, double)> sizes, PrintSpec s) {
  final pages = s.pages ?? List.generate(sizes.length, (i) => i);
  final copies = s.copies.clamp(1, 99);
  final margin = s.margin.mm * mmToPt;
  return [
    for (var k = 0; k < copies; k++)
      for (final i in pages)
        () {
          final (dw, dh) = sizes[i];
          var w = s.paper == PaperSize.asIs ? dw : s.paper.wMm * mmToPt;
          var h = s.paper == PaperSize.asIs ? dh : s.paper.hMm * mmToPt;
          final land = switch (s.orient) {
            PrintOrient.landscape => true,
            PrintOrient.portrait => false,
            PrintOrient.auto => dw > dh,
          };
          if (land != (w > h) && w != h) (w, h) = (h, w);
          return (page: i, width: w, height: h, margin: margin);
        }(),
  ];
}

/// ملف PDF جاهز للطباعة حسب [s]: الصفحات المختارة، على الورق والهوامش المطلوبة، بعدد النسخ،
/// وبالأبيض والأسود إذا طُلب (الأبيض والأسود يُحوَّل لصور رمادية بدقة [grayDpi]).
Future<Uint8List> layoutForPrint(Uint8List pdf, PrintSpec s, {double grayDpi = 150}) async {
  final doc = await PdfDocument.openData(pdf, sourceName: 'nexa-print-src');
  final List<(double, double)> sizes;
  try {
    sizes = [for (final p in doc.pages) (p.width, p.height)];
  } finally {
    await doc.dispose();
  }
  if (sizes.isEmpty) throw StateError('الملف بلا صفحات');
  for (final i in s.pages ?? const <int>[]) {
    if (i < 0 || i >= sizes.length) throw RangeError('الصفحة ${i + 1} غير موجودة (عدد الصفحات ${sizes.length})');
  }
  Uint8List out;
  if (s.keepsLayout && s.copies <= 1) {
    out = s.pages == null ? pdf : await pickPages(pdf, s.pages!);
  } else {
    out = await imposePages(pdf, printPlan(sizes, s));
  }
  if (s.gray) out = await grayscalePdf(out, dpi: grayDpi);
  return out;
}

/// كل صفحة صورة رمادية بنفس مقاسها.
Future<Uint8List> grayscalePdf(Uint8List pdf, {double dpi = 150}) async {
  final d = await PdfDocument.openData(pdf, sourceName: 'nexa-gray');
  try {
    final out = pw.Document();
    for (final page in d.pages) {
      final k = dpi / 72.0;
      final w = (page.width * k).round(), h = (page.height * k).round();
      final r = await page.render(fullWidth: w.toDouble(), fullHeight: h.toDouble(), width: w, height: h, backgroundColor: 0xFFFFFFFF);
      if (r == null) throw StateError('تعذّر تجهيز الصفحة ${page.pageNumber}');
      final Uint8List jpg;
      try {
        final im = img.Image.fromBytes(width: r.width, height: r.height, bytes: Uint8List.fromList(r.pixels).buffer, order: img.ChannelOrder.bgra, numChannels: 4);
        jpg = img.encodeJpg(img.grayscale(im.convert(numChannels: 3)), quality: 88);
      } finally {
        r.dispose();
      }
      final image = pw.MemoryImage(jpg);
      out.addPage(pw.Page(
        pageFormat: PdfPageFormat(page.width, page.height, marginAll: 0),
        margin: pw.EdgeInsets.zero,
        build: (_) => pw.SizedBox.expand(child: pw.Image(image, fit: pw.BoxFit.fill)),
      ));
    }
    return await out.save();
  } finally {
    await d.dispose();
  }
}

/// جداول إكسل للطباعة: الأوراق [sheets] (null = الظاهرة كلها)، ونطاق خلايا اختياري مثل «A1:D20» على كل ورقة.
/// يرمي خطأ مفهوماً إذا النطاق غير صحيح.
List<(String, List<List<String>>)> excelPrintTables(XlsxWorkbook wb, {List<int>? sheets, String? range}) {
  final r = range == null || range.trim().isEmpty ? null : parseRange(range.trim().toUpperCase().replaceAll(' ', ''));
  if (range != null && range.trim().isNotEmpty && r == null) throw const FormatException('اكتب النطاق مثل A1:D20');
  final idx = sheets ?? [for (var i = 0; i < wb.sheets.length; i++) if (!wb.sheets[i].hidden) i];
  final out = <(String, List<List<String>>)>[];
  for (final i in idx) {
    if (i < 0 || i >= wb.sheets.length) continue;
    final s = wb.sheets[i];
    var rows = s.rows;
    if (r != null) {
      rows = [
        for (var y = r.$1; y <= r.$3 && y < s.rows.length; y++)
          [for (var x = r.$2; x <= r.$4; x++) x < s.rows[y].length ? s.rows[y][x] : ''],
      ];
    }
    // الصفوف الفارغة كلياً في الآخر لا تُطبع
    while (rows.isNotEmpty && rows.last.every((c) => c.trim().isEmpty)) {
      rows = rows.sublist(0, rows.length - 1);
    }
    if (rows.isNotEmpty) out.add((s.name, rows));
  }
  if (out.isEmpty) throw const FormatException('لا توجد بيانات في الأوراق أو النطاق المختار');
  return out;
}

Future<Uint8List> excelPrintPdf(XlsxWorkbook wb, PdfFonts fonts, {List<int>? sheets, String? range}) =>
    tablesToPdf(excelPrintTables(wb, sheets: sheets, range: range), fonts);

/// النص المحدد فقط للطباعة.
Future<Uint8List> selectionPrintPdf(String text, PdfFonts fonts) {
  final t = text.trim();
  if (t.isEmpty) throw const FormatException('حدّد نصاً أولاً');
  return textToPdf(t, fonts);
}
