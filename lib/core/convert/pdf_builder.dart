import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../output_style.dart';
import 'rtl_text.dart';
import '../ooxml/docx_parser.dart';
import '../ooxml/package.dart' show startsRtl;
import '../ooxml/pptx_parser.dart';

/// خطوط PDF (نوتو نسخ: فيها كل أشكال الحروف العربية + الإنجليزي والأرقام).
class PdfFonts {
  PdfFonts(ByteData regular, ByteData bold)
      : regular = pw.Font.ttf(regular),
        bold = pw.Font.ttf(bold);
  final pw.Font regular;
  final pw.Font bold;

  /// المسافة بين الكلمات أوسع شوية: مكتبة PDF ترسم ذيل الحرف الأخير (ر، و، د) فوك المسافة.
  pw.ThemeData get theme {
    final t = pw.ThemeData.withFont(base: regular, bold: bold);
    return t.copyWith(defaultTextStyle: t.defaultTextStyle.copyWith(wordSpacing: 1.7));
  }
}

pw.TextDirection _dir(String s) => startsRtl(s) ? pw.TextDirection.rtl : pw.TextDirection.ltr;

const _margin = pw.EdgeInsets.all(28);

// ---------------- وورد -> PDF ----------------
Future<Uint8List> docxToPdf(DocxDocument d, PdfFonts fonts) async {
  final doc = pw.Document();
  doc.addPage(pw.MultiPage(
    pageFormat: PdfPageFormat.a4,
    margin: _margin,
    theme: fonts.theme,
    textDirection: pw.TextDirection.rtl,
    build: (ctx) => [for (final b in d.blocks) ..._pdfBlock(b)],
  ));
  return doc.save();
}

List<pw.Widget> _pdfBlock(DocBlock b) {
  switch (b) {
    case DocParagraph p:
      return [_pdfParagraph(p)];
    case DocTable t:
      return [_pdfTable(t)];
  }
}

pw.Widget _pdfParagraph(DocParagraph p) {
  final text = p.plainText;
  final rtl = p.rtl ?? startsRtl(text);
  final heading = switch (p.headingLevel) { 1 => 18.0, 2 => 16.0, 3 => 14.0, 0 => null, _ => 13.0 };
  final widgets = <pw.Widget>[];
  final spans = <pw.InlineSpan>[];
  // سطر عربي يبدي بـ«•» أو بإنجليزي: علامة RLM بأول كل قطعة نص تبدي بكلمة جديدة تثبّت الاتجاه
  // (مكتبة PDF تحدد الاتجاه لكل قطعة لحالها، وبدون العلامة تنقلب الكلمات). ما تنحط بنص كلمة حتى الحروف تبقى متصلة.
  final marks = rtl && RegExp('[\u0600-\u06FF]').hasMatch(text);
  var atWordStart = true;
  String mark(String s) {
    if (!marks || s.isEmpty) return s;
    final out = atWordStart ? rtlMark(s) : s;
    atWordStart = RegExp(r'\s$').hasMatch(s);
    return out;
  }

  if (p.listItem) spans.add(pw.TextSpan(text: mark('•  ')));
  for (final r in p.runs) {
    if (r.image != null) {
      widgets.add(pw.Padding(
        padding: const pw.EdgeInsets.symmetric(vertical: 4),
        child: pw.Image(pw.MemoryImage(r.image!), fit: pw.BoxFit.scaleDown, height: 220),
      ));
      continue;
    }
    spans.add(pw.TextSpan(
      text: mark(outDigits(r.text)),
      style: pw.TextStyle(
        fontWeight: (r.bold || p.headingLevel > 0) ? pw.FontWeight.bold : null,
        fontStyle: r.italic ? pw.FontStyle.italic : null,
        decoration: r.underline
            ? pw.TextDecoration.underline
            : (r.strike ? pw.TextDecoration.lineThrough : null),
        fontSize: r.sizePt ?? heading,
        color: r.color == null ? null : PdfColor.fromInt(r.color!),
      ),
    ));
  }
  final hasText = spans.any((s) => s is pw.TextSpan && (s.text ?? '').trim().isNotEmpty);
  if (hasText) {
    widgets.insert(
      0,
      pw.RichText(
        textDirection: rtl ? pw.TextDirection.rtl : pw.TextDirection.ltr,
        textAlign: switch (p.align) {
          DocAlign.start => pw.TextAlign.start,
          DocAlign.center => pw.TextAlign.center,
          DocAlign.end => pw.TextAlign.end,
          DocAlign.justify => pw.TextAlign.justify,
        },
        text: pw.TextSpan(children: spans, style: const pw.TextStyle(fontSize: 11, lineSpacing: 3)),
      ),
    );
  }
  if (widgets.isEmpty) return pw.SizedBox(height: 8);
  return pw.Padding(
    padding: pw.EdgeInsets.only(bottom: 5, top: p.headingLevel > 0 ? 6 : 0),
    child: pw.Column(
      crossAxisAlignment: rtl ? pw.CrossAxisAlignment.end : pw.CrossAxisAlignment.start,
      children: widgets,
    ),
  );
}

pw.Widget _pdfTable(DocTable t) {
  final n = t.gridCount;
  if (n == 0 || t.rows.isEmpty) return pw.SizedBox();
  final widths = t.gridWidths.isNotEmpty
      ? {for (var i = 0; i < n; i++) i: pw.FlexColumnWidth(t.gridWidths[i].toDouble())}
      : {for (var i = 0; i < n; i++) i: const pw.FlexColumnWidth(1)};
  // جدول PDF ما يدعم الدمج، فالخلية المدموجة تنعرض بأول عمود والباقي فارغ
  final rows = <pw.TableRow>[];
  for (final r in t.rows) {
    final cells = List<pw.Widget>.filled(n, pw.SizedBox());
    for (final c in r) {
      if (c.gridStart < n) {
        cells[c.gridStart] = pw.Padding(
          padding: const pw.EdgeInsets.all(3),
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.stretch,
            children: [for (final b in c.blocks) ..._pdfBlock(b)],
          ),
        );
      }
    }
    rows.add(pw.TableRow(children: t.rtl ? cells.reversed.toList() : cells));
  }
  final w = t.rtl
      ? {for (final e in widths.entries) n - 1 - e.key: e.value}
      : widths;
  return pw.Padding(
    padding: const pw.EdgeInsets.symmetric(vertical: 6),
    child: pw.Table(
      border: pw.TableBorder.all(width: 0.6, color: PdfColors.grey700),
      columnWidths: w,
      children: rows,
    ),
  );
}

// ---------------- جدول (إكسل/CSV) -> PDF ----------------
Future<Uint8List> tablesToPdf(List<(String, List<List<String>>)> sheets, PdfFonts fonts) async {
  final doc = pw.Document();
  for (final (title, rows) in sheets) {
    final nonEmpty = orderForRtl(rows.where((r) => r.any((c) => c.trim().isNotEmpty)).toList());
    if (nonEmpty.isEmpty) continue;
    final cols = nonEmpty.first.length;
    final landscape = cols > 6;
    final size = cols > 12 ? 6.5 : (cols > 8 ? 7.5 : 9.0);
    doc.addPage(pw.MultiPage(
      pageFormat: landscape ? PdfPageFormat.a4.landscape : PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(20),
      theme: fonts.theme,
      textDirection: pw.TextDirection.rtl,
      header: (ctx) => pw.Padding(
        padding: const pw.EdgeInsets.only(bottom: 6),
        child: pw.Text(outDigits(title), style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 12)),
      ),
      build: (ctx) => [
        pw.Table(
          border: pw.TableBorder.all(width: 0.5, color: PdfColors.grey700),
          children: [
            for (var i = 0; i < nonEmpty.length; i++)
              pw.TableRow(
                decoration: i == 0 ? const pw.BoxDecoration(color: PdfColors.grey300) : null,
                children: [
                  for (final c in nonEmpty[i])
                    pw.Padding(
                      padding: const pw.EdgeInsets.all(2.5),
                      child: pw.Text(outDigits(c), textDirection: _dir(c), style: pw.TextStyle(fontSize: size)),
                    ),
                ],
              ),
          ],
        ),
      ],
    ));
  }
  return doc.save();
}

// ---------------- نص -> PDF ----------------
Future<Uint8List> textToPdf(String text, PdfFonts fonts) async {
  final doc = pw.Document();
  final lines = text.replaceAll('\r\n', '\n').split('\n');
  doc.addPage(pw.MultiPage(
    pageFormat: PdfPageFormat.a4,
    margin: _margin,
    theme: fonts.theme,
    textDirection: pw.TextDirection.rtl,
    build: (ctx) => [
      for (final l in lines)
        l.trim().isEmpty
            ? pw.SizedBox(height: 8)
            : pw.Text(outDigits(l), textDirection: _dir(l), style: const pw.TextStyle(fontSize: 11, lineSpacing: 3)),
    ],
  ));
  return doc.save();
}

// ---------------- بوربوينت -> PDF ----------------
Future<Uint8List> pptxToPdf(PptxPresentation p, PdfFonts fonts) async {
  final doc = pw.Document();
  for (final s in p.slides) {
    doc.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4.landscape,
      margin: _margin,
      theme: fonts.theme,
      textDirection: pw.TextDirection.rtl,
      build: (ctx) => [
        for (final item in s.items)
          switch (item) {
            SlideText t => pw.Padding(
                padding: pw.EdgeInsets.only(bottom: 5, right: t.isTitle ? 0 : 12.0 + t.level * 14),
                child: pw.Text(
                  outDigits(t.isTitle ? t.text : '•  ${t.text}'),
                  textDirection: _dir(t.text),
                  style: pw.TextStyle(
                    fontSize: t.isTitle ? 22 : 14,
                    fontWeight: (t.isTitle || t.bold) ? pw.FontWeight.bold : null,
                  ),
                ),
              ),
            SlideImage img => pw.Image(pw.MemoryImage(img.bytes), height: 260, fit: pw.BoxFit.contain),
            SlideTable tb when tb.rows.isNotEmpty && tb.rows.first.isNotEmpty => pw.Table(
                border: pw.TableBorder.all(width: 0.5),
                children: [
                  for (final r in orderForRtl(tb.rows))
                    pw.TableRow(children: [
                      for (final c in r)
                        pw.Padding(padding: const pw.EdgeInsets.all(3), child: pw.Text(outDigits(c), textDirection: _dir(c))),
                    ]),
                ],
              ),
            SlideTable _ => pw.SizedBox(),
          },
      ],
    ));
  }
  return doc.save();
}

// ---------------- صور -> PDF ----------------
enum ImageFit { a4Contain, a4Full, original }

Future<Uint8List> imagesToPdf(List<Uint8List> images, {ImageFit fit = ImageFit.a4Contain}) async {
  final doc = pw.Document();
  for (final bytes in images) {
    final img = pw.MemoryImage(bytes);
    if (fit == ImageFit.original) {
      final w = (img.width ?? 595).toDouble();
      final h = (img.height ?? 842).toDouble();
      // 96 نقطة بالإنج تقريباً حتى الحجم يكون طبيعي
      doc.addPage(pw.Page(
        pageFormat: PdfPageFormat(w * 0.75, h * 0.75, marginAll: 0),
        build: (ctx) => pw.Image(img, fit: pw.BoxFit.fill),
      ));
    } else {
      final landscape = (img.width ?? 1) > (img.height ?? 1);
      doc.addPage(pw.Page(
        pageFormat: landscape ? PdfPageFormat.a4.landscape : PdfPageFormat.a4,
        margin: fit == ImageFit.a4Full ? pw.EdgeInsets.zero : const pw.EdgeInsets.all(20),
        build: (ctx) => pw.Center(child: pw.Image(img, fit: pw.BoxFit.contain)),
      ));
    }
  }
  return doc.save();
}

/// جدول PDF ما يقلب الأعمدة وحده: إذا الجدول عربي نعكس ترتيب الأعمدة
/// حتى أول عمود (ت) يطلع باليمين مثل الإكسل والوورد. كل الصفوف تتساوى بالطول أول.
List<List<String>> orderForRtl(List<List<String>> rows) {
  if (rows.isEmpty) return rows;
  final width = rows.fold<int>(0, (m, r) => r.length > m ? r.length : m);
  final rtl = rows.take(12).expand((r) => r).any(startsRtl);
  return [
    for (final r in rows)
      () {
        final full = [...r, for (var i = r.length; i < width; i++) ''];
        return rtl ? full.reversed.toList() : full;
      }(),
  ];
}
