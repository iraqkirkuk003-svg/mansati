import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/convert/pdf_builder.dart' show PdfFonts;
import 'package:nexa/core/convert/pdf_to_docx.dart';
import 'package:nexa/core/pdf/pdf_layout.dart';
import 'package:nexa/core/translate/pdf_translate.dart';
import 'package:pdf/pdf.dart' show PdfColor, PdfPageFormat;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart';

/// تحليل شكل PDF (فقرات كاملة، عناوين، صور) ← تحويل لوورد بنفس الشكل، وترجمة فقرة فقرة.
/// الملف مصنوع هنا بنفس شكل ملفات التجربة: عنوان كبير بالنص، رسمة بيها كتابة، عناوين ملونة عريضة،
/// فقرات بعدة أسطر، وقائمة مرقمة. النواتج تنكتب بـ build/test_out/pdf_layout.
const _para1 = 'Artificial Intelligence (AI) is a type of technology that allows computers to perform tasks that usually '
    'require human intelligence. These tasks can include understanding language, recognizing pictures, '
    'solving problems, and learning from information.';
const _para2 = 'The environment includes the air, water, land, plants, animals, and the places where people live. A clean '
    'and healthy environment supports life and helps communities thrive.';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final out = Directory('build/test_out/pdf_layout')..createSync(recursive: true);
  late PdfFonts fonts;
  late String src;

  setUpAll(() async {
    await pdfrxInitialize();
    ByteData bd(String f) => ByteData.sublistView(File('assets/fonts/$f').readAsBytesSync());
    fonts = PdfFonts(bd('NotoNaskhArabic-Regular.ttf'), bd('NotoNaskhArabic-Bold.ttf'));
    final d = pw.Document();
    const blue = PdfColor.fromInt(0xFF234B68);
    d.addPage(pw.Page(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(54),
      build: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.Center(child: pw.Text('Artificial Intelligence', style: pw.TextStyle(font: pw.Font.helveticaBold(), fontSize: 23, color: blue))),
        pw.SizedBox(height: 16),
        pw.Center(
          child: pw.Container(
            width: 300,
            height: 90,
            decoration: pw.BoxDecoration(color: const PdfColor.fromInt(0xFFDCE8F2), border: pw.Border.all(color: blue, width: 2), borderRadius: pw.BorderRadius.circular(8)),
            alignment: pw.Alignment.center,
            child: pw.Text('DATA IDEAS', style: pw.TextStyle(font: pw.Font.times(), fontSize: 12, color: blue)),
          ),
        ),
        pw.SizedBox(height: 20),
        pw.Text('What Is Artificial Intelligence?', style: pw.TextStyle(font: pw.Font.helveticaBold(), fontSize: 15, color: blue)),
        pw.SizedBox(height: 8),
        pw.Text(_para1, style: pw.TextStyle(font: pw.Font.helvetica(), fontSize: 10.5)),
        pw.SizedBox(height: 14),
        pw.Text('Why the Environment Matters', style: pw.TextStyle(font: pw.Font.helveticaBold(), fontSize: 15, color: blue)),
        pw.SizedBox(height: 8),
        pw.Text(_para2, style: pw.TextStyle(font: pw.Font.helvetica(), fontSize: 10.5)),
        pw.SizedBox(height: 14),
        for (final s in ['1. Set a goal: Choose one skill.', '2. Make time: Study every day.'])
          pw.Padding(
            padding: const pw.EdgeInsets.only(bottom: 4),
            child: pw.RichText(
              text: pw.TextSpan(children: [
                pw.TextSpan(text: s.substring(0, s.indexOf(':') + 1), style: pw.TextStyle(font: pw.Font.helveticaBold(), fontSize: 10.5)),
                pw.TextSpan(text: s.substring(s.indexOf(':') + 1), style: pw.TextStyle(font: pw.Font.helvetica(), fontSize: 10.5)),
              ]),
            ),
          ),
      ]),
    ));
    src = '${out.path}/source.pdf';
    File(src).writeAsBytesSync(await d.save());
  });

  test('تحليل الصفحة: فقرات كاملة، عناوين، رسمة بيها كتابة، وقائمة', () async {
    final doc = await PdfDocument.openFile(src);
    try {
      final lay = await analyzePage(doc, 0);
      final texts = [for (final p in lay.paras) p.text];
      // الفقرة الطويلة (عدة أسطر بالملف) تطلع فقرة وحدة كاملة
      expect(texts, contains(_para1));
      expect(texts, contains(_para2));
      final title = lay.paras.firstWhere((p) => p.text == 'Artificial Intelligence');
      expect(title.heading, isTrue);
      expect(title.bold, isTrue);
      expect(title.align, LayoutAlign.center);
      expect(title.size, closeTo(23, 0.6));
      final h = lay.paras.firstWhere((p) => p.text == 'What Is Artificial Intelligence?');
      expect(h.heading && h.bold, isTrue);
      expect(h.color & 0xFFFFFF, 0x234B68);
      final body = lay.paras.firstWhere((p) => p.text == _para1);
      expect(body.heading, isFalse);
      expect(body.lines.length, greaterThan(1));
      // القائمة: كل بند فقرة، والبداية العريضة محفوظة
      final item = lay.paras.firstWhere((p) => p.text.startsWith('1. Set a goal:'));
      expect(item.text, '1. Set a goal: Choose one skill.');
      expect(item.boldPrefix, '1. Set a goal:'.length);
      expect(texts.where((t) => t.startsWith('2. Make time')).length, 1);
      // الرسمة صورة، والكتابة الي عليها جزء منها
      expect(lay.images.length, 1);
      expect(lay.images.first.width, closeTo(300, 12));
      expect(lay.paras.firstWhere((p) => p.text == 'DATA IDEAS').inImage, isTrue);
    } finally {
      await doc.dispose();
    }
  });

  test('PDF ← وورد بنفس الشكل: فقرات كاملة، عناوين عريضة بحجمها ولونها، صورة حقيقية', () async {
    final bytes = (await pdfToRichDocx(src))!;
    File('${out.path}/converted.docx').writeAsBytesSync(bytes);
    final z = ZipDecoder().decodeBytes(bytes);
    final xml = utf8.decode(z.findFile('word/document.xml')!.content as List<int>);
    expect(z.files.where((f) => f.name.startsWith('word/media/')).length, 1);
    expect(xml, contains('<w:drawing>'));
    final paras = RegExp(r'<w:p>.*?</w:p>').allMatches(xml).map((m) => m[0]!).toList();
    String textOf(String p) => RegExp(r'<w:t[^>]*>([^<]*)</w:t>').allMatches(p).map((m) => m[1]).join();
    final texts = [for (final p in paras) textOf(p)];
    expect(texts, contains(_para1), reason: 'الفقرة كاملة مو سطر سطر');
    expect(texts.any((t) => t.contains('صفحة')), isFalse);
    expect(texts.contains('DATA IDEAS'), isFalse, reason: 'كتابة الرسمة جزء من الصورة');
    final h = paras.firstWhere((p) => textOf(p) == 'What Is Artificial Intelligence?');
    expect(h, contains('<w:b/>'));
    expect(h, contains('<w:sz w:val="30"/>'));
    expect(h, contains('234B68'));
    expect(h, contains('<w:bidi w:val="0"/>'), reason: 'الإنجليزي من اليسار (علامة الاستفهام بمكانها)');
    final t = paras.firstWhere((p) => textOf(p) == 'Artificial Intelligence');
    expect(t, contains('<w:jc w:val="center"/>'));
    final item = paras.firstWhere((p) => textOf(p).startsWith('1. Set a goal'));
    expect(RegExp(r'<w:r><w:rPr><w:b/>').allMatches(item).length, 1, reason: 'بس «1. Set a goal:» عريض');
    // التسلسل: العنوان ثم الصورة ثم العنوان الفرعي
    final iTitle = xml.indexOf('Artificial Intelligence</w:t>'), iImg = xml.indexOf('<w:drawing>'), iH = xml.indexOf('What Is Artificial');
    expect(iTitle < iImg && iImg < iH, isTrue);
  });

  test('ترجمة PDF: كل فقرة تتترجم كاملة وتنكتب بمكانها بحجمها', () async {
    final asked = <String>[];
    Future<List<String>> tr(List<String> items) async {
      asked.addAll(items);
      return [
        for (final s in items)
          s == _para1
              ? 'الذكاء الاصطناعي هو نوع من التقنيات التي تتيح للحواسيب تنفيذ مهام تتطلب عادةً ذكاءً بشرياً. ويمكن أن تشمل هذه المهام فهم اللغة والتعرف على الصور وحل المشكلات والتعلم من المعلومات.'
              : s.startsWith('1.')
                  ? '1. ضع هدفاً: اختر مهارة واحدة.'
                  : 'ترجمة: $s',
      ];
    }

    final r = await translatePdf(src, tr,
        toArabic: true, font: fonts.regular, arabicFont: fonts.regular, arabicBold: fonts.bold);
    File('${out.path}/translated.pdf').writeAsBytesSync(r.pdf);
    // الفقرة الطويلة انطلبت ترجمتها مرة وحدة كاملة (مو أسطر مقطعة)
    expect(asked, contains(_para1));
    expect(asked.where((s) => s.startsWith('require human')).isEmpty, isTrue);
    expect(r.scannedPages, isEmpty);
    // الناتج: نقرا نصه من جديد، والترجمة الطويلة موجودة كلها وبحجم مقروء (مو مصغرة)
    final doc = await PdfDocument.openData(r.pdf, sourceName: 'tr');
    try {
      final lay = await analyzePage(doc, 0);
      bool arabic(String x) => RegExp('[\u0600-\u06FF\uFB50-\uFEFF]').hasMatch(x);
      // الترجمة الطويلة بحجم قريب من الأصل وتلتف على أكثر من سطر (مو مصغّرة بسطر واحد)
      final arLines = [for (final p in lay.paras) for (final l in p.lines) if (arabic(l.text) && !l.text.contains('ترجمة')) l];
      final total = arLines.fold<int>(0, (n, l) => n + l.text.length);
      expect(total, greaterThan(120), reason: [for (final p in lay.paras) '${p.size} ${p.text}'].join('\n'));
      expect(arLines.where((l) => l.size > 8.5 && l.text.length > 30).length, greaterThanOrEqualTo(2),
          reason: 'حجم الخط قريب من الأصل 10.5 والفقرة على أكثر من سطر');
    } finally {
      await doc.dispose();
    }
  });
}
