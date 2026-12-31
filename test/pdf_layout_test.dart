import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/convert/pdf_builder.dart' show PdfFonts;
import 'package:nexa/core/convert/office_convert.dart';
import 'package:nexa/core/convert/pdf_to_docx.dart';
import 'package:nexa/core/pdf/pdf_layout.dart';
import 'package:nexa/core/pdf/pdf_tables.dart';
import 'package:nexa/core/tables/table_source.dart' show loadTableFile;
import 'package:nexa/core/translate/pdf_translate.dart';
import 'package:pdf/pdf.dart' show PdfColor, PdfPageFormat;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart';

import 'ooxml_check.dart';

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

  test('اتجاه السطر العربي بيه إنجليزي بأوله أو بقوسين: تجربة أشكال (صورة للمراجعة)', () async {
    const lines = [
      '• (GC) كروماتوغرافيا الغاز تُستخدم لفصل المكونات المتطايرة في الخليط.',
      'كروماتوغرافيا الغاز (GC) تُستخدم لفصل المكونات المتطايرة في الخليط.',
      'GC كروماتوغرافيا الغاز تُستخدم لفصل المكونات.',
      'الكروماتوغرافيا الطبقية الرقيقة (TLC)',
      'جزيء ماء H2O و m/z ونسبة 151.165',
      '١. الترشيح.',
    ];
    String rlm(String s) => '\u200F$s';
    String iso(String s) => s.replaceAllMapped(RegExp(r'[A-Za-z0-9][A-Za-z0-9./\-]*'), (m) => '\u2066${m[0]}\u2069');
    final d = pw.Document();
    d.addPage(pw.Page(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(30),
      build: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
        for (final (name, f) in [('plain', (String s) => s), ('rlm', rlm), ('isolate', iso), ('rlm+isolate', (String s) => rlm(iso(s)))]) ...[
          pw.Text(name, style: pw.TextStyle(font: pw.Font.helveticaBold(), fontSize: 9)),
          for (final l in lines)
            pw.Text(f(l),
                textDirection: pw.TextDirection.rtl,
                textAlign: pw.TextAlign.right,
                style: pw.TextStyle(font: fonts.regular, fontFallback: [pw.Font.helvetica()], fontSize: 12)),
          pw.SizedBox(height: 8),
        ],
        pw.Text('rich: RLM in every span', style: pw.TextStyle(font: pw.Font.helveticaBold(), fontSize: 9)),
        pw.RichText(
          textDirection: pw.TextDirection.rtl,
          textAlign: pw.TextAlign.right,
          text: pw.TextSpan(style: pw.TextStyle(font: fonts.regular, fontFallback: [pw.Font.helvetica()], fontSize: 12), children: [
            pw.TextSpan(text: rtlMark('•  ')),
            pw.TextSpan(text: rtlMark('(GC) كروماتوغرافيا الغاز تُستخدم لفصل المكونات المتطايرة في الخليط.')),
          ]),
        ),
        pw.Text('wrapped rtlMark (width 260)', style: pw.TextStyle(font: pw.Font.helveticaBold(), fontSize: 9)),
        pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.SizedBox(
            width: 260,
            child: pw.Text(
                rtlMark('تُعدّ تقنيات TLC وHPLC والكروماتوغرافيا العمودية تقنيات ذات صلة (نفس مبدأ الفصل) وتُستخدم GC (Gas Chromatography) لفصل المكونات المتطايرة في الخليط m/z 151.165.'),
                textDirection: pw.TextDirection.rtl,
                textAlign: pw.TextAlign.right,
                style: pw.TextStyle(font: fonts.regular, fontFallback: [pw.Font.helvetica()], fontSize: 12)),
          ),
        ),
        pw.Text('rich: RLM span + bullet span', style: pw.TextStyle(font: pw.Font.helveticaBold(), fontSize: 9)),
        pw.RichText(
          textDirection: pw.TextDirection.rtl,
          textAlign: pw.TextAlign.right,
          text: pw.TextSpan(style: pw.TextStyle(font: fonts.regular, fontFallback: [pw.Font.helvetica()], fontSize: 12), children: const [
            pw.TextSpan(text: '\u200F'),
            pw.TextSpan(text: '•  '),
            pw.TextSpan(text: '(GC) كروماتوغرافيا الغاز تُستخدم لفصل المكونات المتطايرة في الخليط.'),
          ]),
        ),
        pw.SizedBox(height: 8),
        pw.Text('wrapped rlm (width 260)', style: pw.TextStyle(font: pw.Font.helveticaBold(), fontSize: 9)),
        pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.SizedBox(
            width: 260,
            child: pw.Text(
                rlm('تُعدّ تقنيات TLC وHPLC والكروماتوغرافيا العمودية تقنيات ذات صلة (نفس مبدأ الفصل) وتُستخدم GC (Gas Chromatography) لفصل المكونات المتطايرة في الخليط m/z 151.165.'),
                textDirection: pw.TextDirection.rtl,
                textAlign: pw.TextAlign.right,
                style: pw.TextStyle(font: fonts.regular, fontFallback: [pw.Font.helvetica()], fontSize: 12)),
          ),
        ),
      ]),
    ));
    File('${out.path}/bidi_probe.pdf').writeAsBytesSync(await d.save());
  });

  test('ترجمة PDF: كلمات بأعمدة (ثلاث بكل سطر) كل وحدة تبقى بعمودها وما تتراكب', () async {
    final d = pw.Document();
    final style = pw.TextStyle(font: pw.Font.times(), fontSize: 13);
    d.addPage(pw.Page(
      pageFormat: PdfPageFormat.a4.landscape,
      margin: const pw.EdgeInsets.all(40),
      build: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.Text('The organic solvents that are usually chosen for extracting :', style: style),
        pw.SizedBox(height: 30),
        for (final row in [
          ['Dichloromethane', 'Hexanes', 'Ethyl Acetate'],
          ['Diethyl ether', 'Toluene', 'Chloroform'],
        ]) ...[
          pw.Row(children: [for (final w in row) pw.SizedBox(width: 230, child: pw.Text(w, style: style))]),
          pw.SizedBox(height: 60),
        ],
      ]),
    ));
    final p = '${out.path}/columns_source.pdf';
    File(p).writeAsBytesSync(await d.save());
    const ar = {
      'Dichloromethane': 'ثنائي كلورو الميثان',
      'Hexanes': 'الهكسانات',
      'Ethyl Acetate': 'أسيتات الإيثيل',
      'Diethyl ether': 'ثنائي إيثيل الإيثر',
      'Toluene': 'التولوين',
      'Chloroform': 'الكلوروفورم',
    };
    final r = await translatePdf(p, (items) async => [for (final s in items) ar[s.trim()] ?? 'المذيبات العضوية التي تُختار عادة للاستخلاص:'],
        toArabic: true, font: fonts.regular, arabicFont: fonts.regular, arabicBold: fonts.bold);
    File('${out.path}/columns_translated.pdf').writeAsBytesSync(r.pdf);
    final doc = await PdfDocument.openData(r.pdf, sourceName: 'cols');
    try {
      final lay = await analyzePage(doc, 0);
      final words = {for (final q in lay.paras) for (final l in q.lines) if (ar.values.any((v) => l.text.contains(v.split(' ').last))) l};
      // كل كلمة لحالها وبعمودها: ما اكو سطرين يتراكبون
      final list = words.toList();
      for (var i = 0; i < list.length; i++) {
        for (var j = i + 1; j < list.length; j++) {
          final a = list[i].rect, b = list[j].rect;
          final overlap = a.left < b.right - 1 && b.left < a.right - 1 && a.top < b.bottom - 1 && b.top < a.bottom - 1;
          expect(overlap, isFalse, reason: 'تراكب: «${list[i].text}» و«${list[j].text}»');
        }
      }
      // كل كلمة موجودة بالناتج (نبحث بأطول كلمة بيها)
      final all = lay.paras.map((q) => q.text).join(' ');
      for (final v in ar.values) {
        // كلمة بدون «لا/لإ/لأ» (الحرف المدموج ينقرا من الـPDF بترتيب ثاني، والرسم نفسه صح)
        final w = (v.split(' ').where((x) => !RegExp('ل[اإأآ]').hasMatch(x)).toList()..sort((a, b) => b.length.compareTo(a.length))).first;
        expect(all.contains(w), isTrue, reason: 'موجودة: $v\n$all');
      }
    } finally {
      await doc.dispose();
    }
  });

  group('الجداول في PDF', () {
    late List<List<Object>> pages;
    setUpAll(() async => pages = await pdfPageParts('test/fixtures/pdf_tables.pdf'));

    test('خلايا مدموجة وتعبئة وشعار داخل خلية، وكلام كل خلية كامل في مكانه', () {
      expect(pages.length, 3);
      final t = pages[0].whereType<PageTable>().toList();
      expect(t.length, 2, reason: '${pages[0]}');
      expect((t[0].rowH.length, t[0].colW.length, t[0].rtl, t[0].ruled), (1, 3, true, true));
      expect(t[0].rows.first, ['جمهورية العراق\nمديرية التجربة الوهمية', '', 'العدد: 145\nالتاريخ: 2026/12/31']);
      expect(t[0].cells[1].images.length, 1, reason: 'الشعار في خليته');
      final s = t[1];
      expect(s.colW.length, 6);
      expect(s.rows[0], ['ت', 'الاسم', 'القسم', 'المبالغ', '', 'الملاحظات']);
      expect(s.rows[1], ['', '', '', 'الراتب', 'المخصصات', '']);
      expect(s.merges.toSet(), {(0, 0, 1, 0), (0, 1, 1, 1), (0, 2, 1, 2), (0, 3, 0, 4), (0, 5, 1, 5)});
      expect(s.cells.first.fill, isNotNull);
      expect(s.rows[2], ['1', 'سعد حسن علي', 'الحسابات', '650000', '75000', '']);
      expect(s.rows[5], ['4', 'زينب محمد رضا', 'الصيانة', '687500', '76500', 'مستمر بالخدمة لغاية نهاية السنة المالية']);
      expect(s.cells.where((c) => c.r == 5 && c.c == 3).first.center, isTrue);
      expect(pages[0].whereType<LayoutPara>().map((p) => p.text), containsAll(['كشف رواتب شهر كانون الأول']));
    });

    test('التواقيع بلا خطوط: جدول بثلاثة أعمدة وثلاثة صفوف', () {
      final g = pages[2].whereType<PageTable>().last;
      expect((g.ruled, g.colW.length), (false, 3));
      expect(g.rows, [
        ['سعد حسن', 'مريم كاظم', 'عمر خالد'],
        ['المحاسب', 'المدقق', 'مدير القسم'],
        ['2026/12/30', '2026/12/30', '2026/12/31'],
      ]);
    });

    test('إلى إكسل: الجدول الممتد على ثلاث صفحات ورقة واحدة، بلا عناوين مكررة ولا صفوف مقطوعة', () {
      final b = pdfPartsToXlsx(pages);
      File('${out.path}/tables.xlsx').writeAsBytesSync(b);
      expect(ooxmlProblems(b), isEmpty);
      final sh = loadTableFile('a.xlsx', b).sheets;
      expect(sh.length, 1);
      final rows = sh.first.rows, people = [for (final r in rows) if (r.length > 3 && RegExp(r'^\d+$').hasMatch(r[0])) r];
      expect([for (final r in people) r[0]], [for (var i = 1; i <= 45; i++) '$i']);
      const names = ['سعد حسن علي', 'مريم كاظم جواد', 'عمر خالد إبراهيم', 'زينب محمد رضا', 'حيدر فاضل عبد الأمير الموسوي'];
      expect([for (final r in people) r[1]], [for (var i = 0; i < 45; i++) names[i % 5]]);
      expect([for (final r in people) num.parse(r[3])], [for (var i = 0; i < 45; i++) 650000 + i * 12500]);
      expect(rows.where((r) => r.contains('المبالغ')).length, 1);
    });

    test('إلى وورد وبوربوينت: جداول حقيقية قابلة للتعديل', () async {
      final d = (await pdfToRichDocx('test/fixtures/pdf_tables.pdf'))!;
      File('${out.path}/tables.docx').writeAsBytesSync(d);
      expect(ooxmlProblems(d), isEmpty);
      final x = utf8.decode(ZipDecoder().decodeBytes(d).findFile('word/document.xml')!.readBytes()!);
      expect('<w:tbl>'.allMatches(x).length, 5);
      expect(x, contains('w:vMerge w:val="restart"'));
      expect(x, contains('<w:gridSpan w:val="2"/>'));
      expect('<w:drawing>'.allMatches(x).length, 1, reason: 'الشعار فقط صورة، لا الجداول');
      final p = pdfPartsToPptx('كشف الرواتب', pages);
      File('${out.path}/tables.pptx').writeAsBytesSync(p);
      expect(ooxmlProblems(p), isEmpty);
    });

    test('جدول بلا خطوط من وورد: أسطر الخلية الملتفة تجتمع', () async {
      final p = await pdfPageParts('test/fixtures/matrix_source.pdf'), t = p.first.whereType<PageTable>().single;
      expect(t.rows.map((r) => r.join('|')), ['الراتب|المحافظة|الرتبة|الاسم|الرقم الإحصائي', '1250.5|ذي قار|ن ض/6|سامر عطيه نوري فالح الحسني|94512077', '980|البصرة|عريف|وليد كامل منصور إبراهيم|83664120', '1100|كركوك|رئيس عرفاء|عبدالامير ثامر راضي حمدان|71900345', '0|Baghdad|Sergeant|Quarterly Report|007']);
      File('${out.path}/open.docx').writeAsBytesSync((await pdfToRichDocx('test/fixtures/matrix_source.pdf'))!);
    });
  });
}
