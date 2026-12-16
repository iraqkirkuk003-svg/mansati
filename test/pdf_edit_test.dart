import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:nexa/core/convert/pdf_builder.dart' show PdfFonts;
import 'package:nexa/core/pdf/pdf_edit.dart';
import 'package:pdf/pdf.dart' show PdfPageFormat;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart';

/// محرر PDF: ملف حقيقي (نص عربي وإنجليزي وجدول) ← تعديل نص، إضافة نص وصورة، مسح منطقة
/// ← نفتح الناتج من جديد ونقرا النص الفعلي الي بيه (مو الي ظنينا كتبناه).
/// الملفات تنكتب بـ build/test_out/pdf_edit وتنفحص مرة ثانية ببرنامج خارجي (pdfplumber).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PdfFonts fonts;
  final out = Directory('build/test_out/pdf_edit')..createSync(recursive: true);

  setUpAll(() async {
    await pdfrxInitialize();
    ByteData bd(String f) => ByteData.sublistView(File('assets/fonts/$f').readAsBytesSync());
    fonts = PdfFonts(bd('NotoNaskhArabic-Regular.ttf'), bd('NotoNaskhArabic-Bold.ttf'));
  });

  Future<Uint8List> source() async {
    final d = pw.Document();
    d.addPage(pw.Page(
      pageFormat: PdfPageFormat.a4,
      theme: fonts.theme,
      build: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
        pw.Text('تقرير الجرد الشهري', textDirection: pw.TextDirection.rtl, style: const pw.TextStyle(fontSize: 20)),
        pw.SizedBox(height: 30),
        pw.Align(alignment: pw.Alignment.centerLeft, child: pw.Text('Monthly Report 2026', style: const pw.TextStyle(fontSize: 14))),
        pw.SizedBox(height: 30),
        pw.Text('الرتبة عريف والرقم 94512077', textDirection: pw.TextDirection.rtl, style: const pw.TextStyle(fontSize: 14)),
        pw.SizedBox(height: 60),
        pw.Text('سطر يجب أن يُمسح', textDirection: pw.TextDirection.rtl, style: const pw.TextStyle(fontSize: 14)),
        pw.SizedBox(height: 40),
        pw.Text('سطر يبقى كما هو', textDirection: pw.TextDirection.rtl, style: const pw.TextStyle(fontSize: 14)),
      ]),
    ));
    return d.save();
  }

  Future<List<PdfTextBlock>> blocksOf(Uint8List bytes, [int page = 0]) async {
    final doc = await PdfDocument.openData(bytes, sourceName: 'check');
    try {
      return (await loadTextBlocks(doc, page)).blocks;
    } finally {
      await doc.dispose();
    }
  }

  test('ترتيب الحروف: العربي من اليمين والأرقام من اليسار', () {
    // ﻥ ﺽ/6 مرسومة: 6 / ض (فراغ) ن من اليسار لليمين
    final chars = [
      (code: 0x36, left: 10.0, right: 16.0, size: 12.0),
      (code: 0x2F, left: 16.0, right: 20.0, size: 12.0),
      (code: 0xFEBD, left: 20.0, right: 30.0, size: 12.0),
      (code: 0xFEE5, left: 36.0, right: 44.0, size: 12.0),
    ];
    expect(lineText(chars, true), 'ن ض/6');
    expect(lineText([(code: 0x41, left: 0.0, right: 6.0, size: 12.0), (code: 0x42, left: 6.0, right: 12.0, size: 12.0)], false), 'AB');
    // "لا" شكل واحد بحرفين (ل ثم ا) لازم يبقى بنفس الترتيب: ملاحظة
    final w = [
      (code: 0x629, left: 0.0, right: 5.0, size: 12.0),
      (code: 0x638, left: 5.0, right: 10.0, size: 12.0),
      (code: 0x62D, left: 10.0, right: 15.0, size: 12.0),
      (code: 0x644, left: 15.0, right: 20.0, size: 12.0),
      (code: 0x645, left: 20.0, right: 25.0, size: 12.0),
    ];
    expect(lineText(w, true, {3: [0x627]}), 'ملاحظة');
    // الضمة تنكتب بعد حرفها: يُمسح
    final m = [
      (code: 0x62D, left: 0.0, right: 5.0, size: 12.0),
      (code: 0x633, left: 5.0, right: 10.0, size: 12.0),
      (code: 0x645, left: 10.0, right: 15.0, size: 12.0),
      (code: 0x64A, left: 15.0, right: 20.0, size: 12.0),
      (code: 0x64F, left: 16.0, right: 19.0, size: 12.0),
    ];
    expect(lineText(m, true), 'يُمسح');
  });

  test('هندسة الصفحة المدوّرة: ذهاب وإياب', () {
    for (var r = 0; r < 4; r++) {
      final g = PageGeom(left: 10, bottom: 20, width: 500, height: 700, rotation: r);
      final (x, y) = g.toPage(123, 45);
      final (dx, dy) = g.toDisplay(x, y);
      expect(dx, closeTo(123, 1e-6));
      expect(dy, closeTo(45, 1e-6));
    }
  });

  test('قراءة النصوص القابلة للتعديل', () async {
    final src = await source();
    File('${out.path}/source.pdf').writeAsBytesSync(src);
    final blocks = await blocksOf(src);
    final texts = blocks.map((b) => b.text).toList();
    // ignore: avoid_print
    print('blocks: $texts');
    expect(texts, contains('تقرير الجرد الشهري'));
    expect(texts, contains('Monthly Report 2026'));
    expect(texts, contains('الرتبة عريف والرقم 94512077'));
    expect(texts, contains('سطر يجب أن يُمسح'), reason: 'الهمزة والضمة بمكانهن');
    expect(texts, contains('سطر يبقى كما هو'), reason: 'الياء الأخيرة ما تطلع سطر لحالها');
    expect(texts.length, 5, reason: 'خمس كتل بالضبط، ماكو حروف شاردة');
    final title = blocks.firstWhere((b) => b.text == 'تقرير الجرد الشهري');
    expect(title.rtl, isTrue);
    expect(title.fontSize, closeTo(20, 1));
    expect(blocks.firstWhere((b) => b.text == 'Monthly Report 2026').rtl, isFalse);
  });

  test('تعديل وإضافة ومسح ← الملف الناتج فعلاً بيه التغييرات', () async {
    final src = await source();
    final blocks = await blocksOf(src);
    // ignore: avoid_print
    print('before: ${blocks.map((x) => x.text).toList()}');
    PdfTextBlock b(String t) => blocks.firstWhere((x) => x.text == t);
    final title = b('تقرير الجرد الشهري');
    final eng = b('Monthly Report 2026');
    final erase = b('سطر يجب أن يُمسح');
    final keep = b('سطر يبقى كما هو');
    final logo = img.Image(width: 40, height: 40);
    img.fill(logo, color: img.ColorRgb8(200, 30, 30));
    final edits = <PdfEdit>[
      ReplaceTextEdit(title, 'تقرير الجرد السنوي'),
      ReplaceTextEdit(eng, 'Annual Report 2027', color: 0xFF1D4ED8),
      AddTextEdit(0, 300, 700, 'ملاحظة مضافة 123'),
      AddImageEdit(0, const DRect(40, 700, 120, 780), img.encodePng(logo)),
      EraseEdit(0, DRect(erase.rect.left - 2, erase.rect.top - 2, erase.rect.right + 2, erase.rect.bottom + 2)),
    ];
    final res = await applyPdfEdits(src, edits, fonts);
    File('${out.path}/edited.pdf').writeAsBytesSync(res.bytes);
    expect(res.removedObjects, greaterThan(0));

    final after = await blocksOf(res.bytes);
    final texts = after.map((x) => x.text).toList();
    // ignore: avoid_print
    print('after: $texts');
    expect(texts, contains('تقرير الجرد السنوي'));
    expect(texts, isNot(contains('تقرير الجرد الشهري')), reason: 'النص القديم لازم ينحذف من الملف، مو يتغطى');
    expect(texts, contains('Annual Report 2027'));
    expect(texts, isNot(contains('Monthly Report 2026')));
    expect(texts, contains('ملاحظة مضافة 123'));
    expect(texts.any((t) => t.contains('يُمسح') || t.contains('يمسح')), isFalse, reason: 'السطر الممسوح لازم يختفي من الملف');
    expect(texts, contains('سطر يبقى كما هو'), reason: 'الباقي ما يتأثر');
    expect(texts, contains('الرتبة عريف والرقم 94512077'));

    // المكان: النص الجديد بنفس سطر القديم، والعربي على نفس الحافة اليمنى
    final nt = after.firstWhere((x) => x.text == 'تقرير الجرد السنوي');
    expect(nt.rect.right, closeTo(title.rect.right, 3));
    expect(nt.rect.cy, closeTo(title.rect.cy, title.rect.height * 0.6));
    expect(nt.fontSize, closeTo(title.fontSize, 1));
    final ne = after.firstWhere((x) => x.text == 'Annual Report 2027');
    expect(ne.rect.left, closeTo(eng.rect.left, 3));
    expect(ne.color, 0xFF1D4ED8);
    final k2 = after.firstWhere((x) => x.text == 'سطر يبقى كما هو');
    expect(k2.rect.top, closeTo(keep.rect.top, 0.5), reason: 'السطر الباقي ما يتحرك');

    // الصورة موجودة بمكانها
    final doc = await PdfDocument.openData(res.bytes, sourceName: 'img');
    try {
      final imgs = await doc.pages[0].loadImages();
      expect(imgs, isNotEmpty, reason: 'الصورة المضافة');
    } finally {
      await doc.dispose();
    }
  });

  test('صفحة مدوّرة: النص المضاف ينكتب بالمكان الي اخترته وبالاتجاه الصح', () async {
    final src = await source();
    // نسوي نسخة مدوّرة 90 بنفس محرك الملفات
    final doc = await PdfDocument.openData(src, sourceName: 'rot');
    late Uint8List rotated;
    try {
      final o = await PdfDocument.createNew(sourceName: 'rot-out');
      try {
        o.pages = [doc.pages[0].rotatedCW90()];
        rotated = await o.encodePdf();
      } finally {
        await o.dispose();
      }
    } finally {
      await doc.dispose();
    }
    final check = await PdfDocument.openData(rotated, sourceName: 'rot-check');
    try {
      expect(check.pages[0].rotation, PdfPageRotation.clockwise90, reason: 'الصفحة لازم تكون مدوّرة فعلاً');
    } finally {
      await check.dispose();
    }
    final res = await applyPdfEdits(rotated, [const AddTextEdit(0, 100, 100, 'Rotated note')], fonts);
    File('${out.path}/rotated.pdf').writeAsBytesSync(res.bytes);
    final after = await blocksOf(res.bytes);
    // ignore: avoid_print
    print('rotated: ${after.map((b) => '${b.text} ${b.rect}').toList()}');
    final n = after.firstWhere((x) => x.text == 'Rotated note');
    expect(n.rect.left, closeTo(100, 3));
    expect(n.rect.top, greaterThanOrEqualTo(99));
    expect(n.rect.top, lessThan(100 + 14 * 1.8));
    expect(n.rect.width, greaterThan(n.rect.height), reason: 'النص أفقي مثل ما تشوفه، مو مايل');
  });

  test('طباعة الصفحة الحالية: ملف بصفحة وحدة هي نفسها', () async {
    final d = pw.Document();
    for (final t in ['First page', 'Second page', 'Third page']) {
      d.addPage(pw.Page(theme: fonts.theme, build: (_) => pw.Text(t)));
    }
    final src = await d.save();
    final one = await singlePage(src, 1);
    final doc = await PdfDocument.openData(one, sourceName: 'one');
    try {
      expect(doc.pages.length, 1);
    } finally {
      await doc.dispose();
    }
    final texts = (await blocksOf(one)).map((b) => b.text).toList();
    expect(texts, ['Second page']);
  });

  test('ملف PDF حقيقي من ليبر أوفيس (مسافات مكتوبة، جدول): قراءة دقيقة وتعديل خلية', () async {
    final src = File('test/fixtures/libreoffice_letter.pdf').readAsBytesSync();
    final dd = await PdfDocument.openData(src, sourceName: 'dbg');
    // ignore: avoid_print
    print('chars:\n${(await debugPageChars(dd, 0, limit: 40)).join('\n')}');
    await dd.dispose();
    final blocks = await blocksOf(src);
    final texts = blocks.map((b) => b.text).toList();
    // ignore: avoid_print
    print('libreoffice: $texts');
    for (final t in [
      'كتاب رسمي - مديرية الشؤون الإدارية',
      'الموضوع: تحديث بيانات المنتسبين',
      'يرجى تحديث البيانات المرفقة قبل نهاية الشهر الحالي.',
      'Reference No. 2026/417',
      'سامر عطية نوري',
      'عريف',
      '94512077',
      'نائب ضابط',
      'مع التقدير',
    ]) {
      expect(texts, contains(t), reason: t);
    }
    final rank = blocks.firstWhere((b) => b.text == 'عريف');
    final res = await applyPdfEdits(src, [ReplaceTextEdit(rank, 'رئيس عرفاء')], fonts);
    File('${out.path}/libreoffice_edited.pdf').writeAsBytesSync(res.bytes);
    final after = (await blocksOf(res.bytes)).map((b) => b.text).toList();
    // ignore: avoid_print
    print('libreoffice after: $after');
    expect(after, contains('رئيس عرفاء'));
    expect(after, isNot(contains('عريف')));
    for (final t in ['سامر عطية نوري', '94512077', 'نائب ضابط', 'الموضوع: تحديث بيانات المنتسبين']) {
      expect(after, contains(t), reason: 'ما لازم يتأثر: $t');
    }
  });

  test('صفحة مدوّرة 90 (ملف حقيقي): النص ينقرا بنفس الدقة، والتعديل بنفس اتجاه الكتابة', () async {
    final src = File('test/fixtures/libreoffice_letter_rotated.pdf').readAsBytesSync();
    final blocks = await blocksOf(src);
    final texts = blocks.map((b) => b.text).toList();
    // ignore: avoid_print
    print('rotated real: $texts');
    for (final t in ['كتاب رسمي - مديرية الشؤون الإدارية', 'Reference No. 2026/417', 'سامر عطية نوري', 'عريف', '94512077']) {
      expect(texts, contains(t), reason: t);
    }
    final rank = blocks.firstWhere((b) => b.text == 'عريف');
    // بالعرض المدوّر الكلمة عمودية (أطول من عرضها)
    expect(rank.rect.height, greaterThan(rank.rect.width));
    final res = await applyPdfEdits(src, [ReplaceTextEdit(rank, 'رئيس عرفاء')], fonts);
    File('${out.path}/rotated_real_edited.pdf').writeAsBytesSync(res.bytes);
    final after = (await blocksOf(res.bytes)).map((b) => b.text).toList();
    expect(after, contains('رئيس عرفاء'));
    expect(after, isNot(contains('عريف')));
    expect(after, contains('سامر عطية نوري'));
  });

  test('حجم الخط الحقيقي = حجم الخط × تكبير المصفوفة (ملفات حجم خطها 1)', () async {
    final src = File('test/fixtures/scaled_text.pdf').readAsBytesSync();
    final blocks = await blocksOf(src);
    final small = blocks.firstWhere((b) => b.text == 'Scaled eleven');
    final big = blocks.firstWhere((b) => b.text == 'Big title');
    expect(small.fontSize, closeTo(11, 0.5));
    expect(big.fontSize, closeTo(24, 0.5));
    // ملف ليبر أوفيس العادي يبقى حجمه طبيعي
    final lo = await blocksOf(File('test/fixtures/libreoffice_letter.pdf').readAsBytesSync());
    for (final b in lo) {
      expect(b.fontSize, inInclusiveRange(6, 30), reason: b.text);
    }
    // التعديل ينكتب بنفس الحجم
    final res = await applyPdfEdits(src, [ReplaceTextEdit(small, 'Edited text')], fonts);
    final after = await blocksOf(res.bytes);
    final e = after.firstWhere((b) => b.text == 'Edited text');
    expect(e.fontSize, closeTo(11, 1.5));
  });

  test('إذا الحذف مو آمن: نغطي بلون الخلفية الحقيقي والباقي يبقى سليم', () async {
    final src = File('test/fixtures/libreoffice_letter.pdf').readAsBytesSync();
    final blocks = await blocksOf(src);
    final rank = blocks.firstWhere((b) => b.text == 'عريف');
    final res = await applyPdfEdits(src, [ReplaceTextEdit(rank, 'رئيس عرفاء')], fonts, forceCover: true);
    expect(res.removedObjects, 0);
    expect(res.coveredAreas, 1);
    File('${out.path}/libreoffice_covered.pdf').writeAsBytesSync(res.bytes);
    final after = (await blocksOf(res.bytes)).map((b) => b.text).toList();
    // ignore: avoid_print
    print('covered after: $after');
    expect(after, contains('رئيس عرفاء'));
    // القديم مخفي تحت التغطية: ما ينقرا ولا يختلط ويّا الجديد
    expect(after, isNot(contains('عريف')));
    for (final t in ['سامر عطية نوري', '94512077', 'نائب ضابط', 'الموضوع: تحديث بيانات المنتسبين']) {
      expect(after, contains(t), reason: 'ما لازم يتأثر: $t');
    }
  });
}
