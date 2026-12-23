import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/reader.dart';
import 'package:pdf/pdf.dart' show PdfPageFormat;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart';

/// القارئ بدون إنترنت على كتاب مصنوع هنا بشكل الكتب الرسمية (بيانات وهمية):
/// تعليم المواضع ← أول وثيقة الأرقام مشكوكة (ما يعرف أشكالها) ← المستخدم يصحح ويعتمد ← القارئ يتعلم
/// ← الوثيقة الثانية (أرقام ثانية بنفس الخط) تنقرى بروحها. والموضوع المطبوع يقراه Tesseract العربي.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late pw.Font font;
  final out = Directory('build/test_out/archive')..createSync(recursive: true);
  String? tesseract;

  setUpAll(() async {
    await pdfrxInitialize();
    font = pw.Font.ttf(ByteData.sublistView(File('assets/fonts/NotoNaskhArabic-Bold.ttf').readAsBytesSync()));
    final w = await Process.run('which', ['tesseract']);
    if (w.exitCode == 0) tesseract = '${w.stdout}'.trim();
  });

  /// كتاب A4: العدد والتاريخ (الأرقام مرسومة مثل ما تبين بالورقة من اليسار)، والموضوع.
  Future<img.Image> letter({required String issueVisual, required String dateVisual, required String subject}) async {
    final d = pw.Document();
    pw.Widget at(double x, double y, String t, {double size = 16, bool rtl = true}) => pw.Positioned(
        left: x,
        top: y,
        child: pw.Text(t, textDirection: rtl ? pw.TextDirection.rtl : pw.TextDirection.ltr, style: pw.TextStyle(font: font, fontSize: size)));
    d.addPage(pw.Page(
      pageFormat: PdfPageFormat.a4,
      margin: pw.EdgeInsets.zero,
      build: (_) => pw.Stack(children: [
        at(240, 40, 'بسم الله الرحمن الرحيم'),
        at(380, 90, 'دائرة الاختبار العامة'),
        at(60, 150, issueVisual, rtl: false),
        at(160, 150, 'العدد/'),
        at(60, 180, dateVisual, rtl: false),
        at(160, 180, 'التاريخ :'),
        at(150, 250, 'الموضوع / $subject', size: 18),
        at(60, 300, 'نص الكتاب للاختبار فقط ولا يحتوي اي بيانات حقيقية', size: 14),
      ]),
    ));
    final doc = await PdfDocument.openData(await d.save(), sourceName: 'letter');
    try {
      final p = doc.pages.first;
      final w = (p.width * 2.5).round(), h = (p.height * 2.5).round();
      final r = (await p.render(fullWidth: w.toDouble(), fullHeight: h.toDouble(), width: w, height: h, backgroundColor: 0xFFFFFFFF))!;
      final im = img.Image.fromBytes(width: r.width, height: r.height, bytes: Uint8List.fromList(r.pixels).buffer, order: img.ChannelOrder.bgra, numChannels: 4);
      r.dispose();
      return im.convert(numChannels: 3);
    } finally {
      await doc.dispose();
    }
  }

  // المواضع بالنسب (A4 = 595×842 نقطة)
  final layout = DocLayout(id: 'l1', kind: DocKind.incoming, name: 'اختبار', zones: [
    Zone('issue', 50 / 595, 145 / 842, 158 / 595, 178 / 842),
    Zone('date', 50 / 595, 176 / 842, 158 / 595, 208 / 842),
    Zone('subject', 120 / 595, 244 / 842, 440 / 595, 282 / 842),
  ]);

  test('قارئ الأرقام: أول مرة يوقف للمراجعة، يتعلم من التصحيح، والوثيقة الثانية ينقراها بروحه', () async {
    final root = Directory.systemTemp.createTempSync('arch_reader');
    final s = await ArchiveStore.open(root);
    final f = s.addFolder(s.addSection(s.addYear(2026).id, 'الادارة').id, 'تعاميم', '٤٥/٢');
    final engine = tesseract == null ? null : ProcessTesseract(tesseract!, 'assets/tessdata');
    final digits = DigitReader();

    // ١) أول كتاب: العدد بالورقة «٤٥/٢/٨١٢» (يبين من اليسار: ٨١٢/٢/٤٥)
    final page1 = await letter(issueVisual: '٨١٢/٢/٤٥', dateVisual: '٢٠٢٦/١٢/٢٢', subject: 'تعميم اداري');
    File('${out.path}/letter1.png').writeAsBytesSync(img.encodePng(page1));
    final r1 = await readDocument(s, page1, layout, engine, digits, kind: DocKind.incoming);
    expect(r1.doubts, containsAll(['number', 'date']), reason: 'ما يعرف أشكال الأرقام بعد: ما يخمن');
    if (engine != null) {
      final crop = layout.zone('subject')!.crop(page1);
      File('${out.path}/subject_crop.png').writeAsBytesSync(img.encodePng(crop));
      final raw = await Process.run(tesseract!, ['${out.path}/subject_crop.png', 'stdout', '-l', 'ara', '--psm', '6', '--tessdata-dir', 'assets/tessdata']);
      final ver = await Process.run(tesseract!, ['${out.path}/subject_crop.png', 'stdout', '-l', 'ara', '--psm', '6', '--tessdata-dir', 'assets/tessdata', '-c', 'dotproduct=generic']);
      final cpu = await Process.run('bash', ['-c', 'which -a tesseract; tesseract --version 2>&1 | head -3; env | grep -i -E "^(lang|lc_|omp|tess)" ; tesseract ${out.path}/subject_crop.png stdout -l ara --psm 6 --tessdata-dir assets/tessdata 2>&1 | od -c | head -5']);
      expect(r1.subject, contains('تعميم'),
          reason: 'الموضوع المطبوع: ${r1.subject} | مباشر: ${raw.exitCode} «${raw.stdout}» «${raw.stderr}» | generic: «${ver.stdout}» «${ver.stderr}» | cpu: ${cpu.stdout} | ${Directory.current.path}');
    }

    // ٢) المستخدم يكتب القيم الصحيحة ويعتمد ← القارئ يتعلم
    final d1 = await s.addDoc(f, DocKind.incoming, [File('${out.path}/letter1.png')], number: '٨١٢', fileRef: '٤٥/٢', date: '2026/12/22');
    expect(learnFromApproved(digits, page1, layout, d1, 2), 2, reason: 'تعلّم من العدد والتاريخ');
    expect(digits.learnedCount, greaterThan(10));

    // ٣) كتاب ثاني بأرقام ثانية (من نفس الأشكال المتعلمة): ينقرى بروحه بلا شك
    final page2 = await letter(issueVisual: '٢٥٦/٢/٤٥', dateVisual: '٢٠٢٦/١٢/٢٥', subject: 'تعميم اداري');
    File('${out.path}/letter2.png').writeAsBytesSync(img.encodePng(page2));
    final r2 = await readDocument(s, page2, layout, engine, digits, kind: DocKind.incoming);
    expect(r2.fileRef, '٤٥/٢', reason: 'من اليمين مثل الورقة');
    expect(r2.number, '٢٥٦');
    expect(r2.date, '2026/12/25');
    expect(r2.doubts.contains('number'), isFalse);
    expect(r2.doubts.contains('date'), isFalse);

    // ٤) الأشكال المتعلمة تنحفظ مع الأرشيف وترجع
    saveDigits(s, digits);
    saveLayouts(s, [layout]);
    await s.save();
    final again = await ArchiveStore.open(root);
    expect(digitsOf(again).learnedCount, digits.learnedCount);
    expect(layoutsOf(again).single.zone('issue')!.l, closeTo(50 / 595, 1e-9));
  });

  test('رقم ما تعلّم شكله يبقى مشكوك (ما يخمن)', () async {
    final s = await ArchiveStore.open(Directory.systemTemp.createTempSync('arch_reader2'));
    final digits = DigitReader();
    final page1 = await letter(issueVisual: '١١١/٢/٤٥', dateVisual: '٢٠٢٦/١٢/٢٢', subject: 'تعميم');
    final d = ArchiveDoc(id: 'x', folderId: 'f', kind: DocKind.incoming, number: '١١١', fileRef: '٤٥/٢', date: '2026/12/22', createdAt: DateTime.now());
    learnFromApproved(digits, page1, layout, d, 2);
    // ٩ و٧ ما مرّوا عليه
    final page2 = await letter(issueVisual: '٩٧٩/٢/٤٥', dateVisual: '٢٠٢٦/١٢/٢٢', subject: 'تعميم');
    final r = await readDocument(s, page2, layout, null, digits, kind: DocKind.incoming);
    expect(r.doubts, contains('number'));
  });

  test('تنظيف الموضوع والجهة', () {
    expect(cleanSubject('الموضوع / نشر تعميم اداري .'), 'نشر تعميم اداري');
    expect(cleanSubject('الموضــوع /\nتعميم'), 'تعميم');
    expect(cleanUnit('إلى/ دائرة الاختبار\nالعامة'), 'دائرة الاختبار العامة');
  });
}
