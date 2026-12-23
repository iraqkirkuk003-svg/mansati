import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/archive_text.dart';
import 'package:nexa/core/archive/line_fit.dart';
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
  /// [dy] = ينزّل كل شي من «العدد» لتحت (ترويسة أطول)، [header] = أسطر الترويسة فوق «العدد» (الأقرب أول)،
  /// [logo] = شعار بكتابة جوه يمين «العدد» (مثل الكتب الحقيقية).
  Future<img.Image> letter(
      {required String issueVisual,
      required String dateVisual,
      required String subject,
      List<String> attachments = const [],
      double dy = 0,
      List<String> header = const [],
      bool logo = false}) async {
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
        for (var i = 0; i < header.length; i++) at(75, 150 + dy - 26.0 * (i + 1), header[i], size: 15),
        if (logo)
          pw.Positioned(
              left: 250,
              top: 60 + dy,
              child: pw.Container(
                  width: 90,
                  height: 90,
                  alignment: pw.Alignment.center,
                  decoration: pw.BoxDecoration(shape: pw.BoxShape.circle, border: pw.Border.all(width: 4)),
                  child: pw.Text('الله اكبر', textDirection: pw.TextDirection.rtl, style: pw.TextStyle(font: font, fontSize: 13)))),
        at(60, 150 + dy, issueVisual, rtl: false),
        at(160, 150 + dy, 'العدد/'),
        at(60, 180 + dy, dateVisual, rtl: false),
        at(160, 180 + dy, 'التاريخ :'),
        at(150, 250 + dy, 'الموضوع / $subject', size: 18),
        at(60, 300 + dy, 'نص الكتاب للاختبار فقط ولا يحتوي اي بيانات حقيقية', size: 14),
        if (attachments.isNotEmpty) at(470, 420, 'المرفقات', size: 16),
        for (var i = 0; i < attachments.length; i++) at(380, 450.0 + i * 28, attachments[i], size: 16),
        at(380, 600, 'نسخة الى', size: 14),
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
    if (engine != null) expect(r1.subject, contains('تعميم'), reason: 'الموضوع المطبوع: ${r1.subject}');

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

  test('قائمة «المرفقات» بالكتاب الأصلي تنقرى بدون إنترنت (عددها وأسماؤها)', () async {
    if (tesseract == null) return;
    final engine = ProcessTesseract(tesseract!, 'assets/tessdata');
    final withAtt = await letter(issueVisual: '٨١٢/٢/٤٥', dateVisual: '٢٠٢٦/١٢/٢٢', subject: 'نقل', attachments: ['(١) صورة كتاب.', '(٢) قائمة الاسماء.']);
    final text = await readPageText(engine, withAtt);
    final names = parseAttachmentList(text);
    expect(names, isNotNull, reason: 'لكى عنوان المرفقات: «$text»');
    expect(names!.length, 2, reason: 'النص: «$text» ← $names');
    expect(names.first, contains('صورة'));
    final none = await letter(issueVisual: '٨١٢/٢/٤٥', dateVisual: '٢٠٢٦/١٢/٢٢', subject: 'نقل');
    expect(await readAttachmentList(engine, none), isNull, reason: 'كتاب بلا قسم مرفقات');
  });

  test('بذرة الأرقام المطبوعة: يقرا تاريخ مطبوع من أول كتاب بدون تعليم', () async {
    final s = await ArchiveStore.open(Directory.systemTemp.createTempSync('seed'));
    final n = seedDigits(s, [for (final (a, t) in digitSeedAssets) (File(a).readAsBytesSync(), t)]);
    expect(n, digitSeedAssets.length, reason: 'كل صور البذرة انقسمت أرقام صح');
    expect(seedDigits(s, const []), 0, reason: 'مرة وحدة بس');
    final page = await letter(issueVisual: '٨١٢/٢/٤٥', dateVisual: '٢٠٢٦/١٢/٢٢', subject: 'نقل');
    final z = Zone('date', 50 / 595, 176 / 842, 158 / 595, 208 / 842);
    final t = await readZoneText(page, z, null, digitsOf(s));
    expect(t, contains('٢٠٢٦'), reason: 'انقرى: $t');
  });

  test('التحديد باللمس: لمسة على التاريخ تحدد سطره بس (مو سطر العدد فوقه)', () async {
    final page = await letter(issueVisual: '٨١٢/٢/٤٥', dateVisual: '٢٠٢٦/١٢/٢٢', subject: 'نقل مراتب');
    final m = InkMap.fromImage(page);
    final r = m.fitAt(95 / 595, 189 / 842)!;
    expect(r.t, greaterThan(168 / 842), reason: 'ما يلزم سطر العدد: $r');
    expect(r.b, lessThan(215 / 842));
    expect(r.l, lessThan(65 / 595));
    // والقراءة من المربع الملموس تطلع التاريخ
    final s = await ArchiveStore.open(Directory.systemTemp.createTempSync('tap'));
    seedDigits(s, [for (final (a, t) in digitSeedAssets) (File(a).readAsBytesSync(), t)]);
    final t = await readZoneText(page, Zone('date', r.l, r.t, r.r, r.b), null, digitsOf(s));
    expect(t, contains('٢٠٢٦'), reason: 'انقرى: $t');
    // لمسة على الموضوع تاخذ العبارة كاملة
    final sj = m.fitAt(250 / 595, 259 / 842)!;
    expect(sj.r - sj.l, greaterThan(100 / 595));
    expect(m.fitAt(560 / 595, 700 / 842), isNull, reason: 'مكان فارغ');
  });

  test('تحديد المواضع تلقائياً من الكلمات (العدد/التاريخ/الموضوع)', () async {
    if (tesseract == null) return;
    final engine = ProcessTesseract(tesseract!, 'assets/tessdata');
    final page = await letter(issueVisual: '٨١٢/٢/٤٥', dateVisual: '٢٠٢٦/١٢/٢٢', subject: 'تعميم اداري');
    final lay = await autoLayout(page, engine, kind: DocKind.outgoing);
    expect(lay, isNotNull);
    final fields = lay!.zones.map((z) => z.field).toSet();
    expect(fields, containsAll(['issue', 'date', 'subject']), reason: '$fields');
    final date = lay.zone('date')!;
    // الأرقام يسار «التاريخ :» (x من 60 لـ ~155 نقطة، y حوالي 180)
    expect(date.l, lessThan(70 / 595));
    expect(date.r, lessThan(165 / 595));
    expect(date.t, lessThan(185 / 842));
    expect(date.b, greaterThan(190 / 842));
    final s = await ArchiveStore.open(Directory.systemTemp.createTempSync('auto'));
    seedDigits(s, [for (final (a, t) in digitSeedAssets) (File(a).readAsBytesSync(), t)]);
    expect(await readZoneText(page, date, engine, digitsOf(s)), contains('٢٠٢٦'));
    final subj = await readZoneText(page, lay.zone('subject')!, engine, digitsOf(s));
    expect(subj, contains('تعميم'));
  });

  test('سطر يشبه اسم جهة (مو قراءة شعار أو رموز)', () {
    expect(looksLikeName('كتيبة الاختبار الثانية'), isTrue);
    expect(looksLikeName('فوج المشسة الثانسي'), isTrue);
    expect(looksLikeName('ظ الل اغ4---'), isFalse);
    expect(looksLikeName('مقر'), isFalse);
    expect(looksLikeName('/٢/١ ٧٨٧٦'), isFalse);
  });

  test('المربع المربوط بكلمة: إذا الكلمة ما بهالكتاب الحقل يبقى للمراجعة (ما يقرا بمكان ثابت)', () async {
    const issue = OcrWord('العدد/', 400, 300, 480, 330, 90);
    const subj = OcrWord('الموضوع', 380, 500, 480, 530, 90);
    final scanA = PageScan({'issue': issue, 'subject': subj}, 1000, 1400, null);
    final taught = anchorLayout(
        DocLayout(id: 'x', kind: DocKind.outgoing, name: 'ش', zones: [Zone('issue', 0.1, 0.21, 0.39, 0.24), Zone('subject', 0.2, 0.35, 0.48, 0.38)]), scanA);
    expect(taught.zone('issue')!.key, 'issue');
    expect(taught.zone('subject')!.key, 'subject');
    // كتاب ثاني: «العدد» نازل ٨٠ نقطة، وما بي «الموضوع»
    final scanB = PageScan({'issue': const OcrWord('العدد/', 400, 380, 480, 410, 90)}, 1000, 1400, null);
    final placed = placeLayout(taught, scanB);
    expect(placed.zone('issue')!.t, closeTo(0.21 + 80 / 1400, 1e-6), reason: 'نزل ويا الكلمة');
    expect(placed.zone('issue')!.l, closeTo(0.1, 1e-6));
    expect(placed.zone('subject'), isNull, reason: 'ما يقرا الموضوع بمكان الكتاب القديم');
    final s = await ArchiveStore.open(Directory.systemTemp.createTempSync('anch'));
    final r = await readDocument(s, img.Image(width: 1000, height: 1400), placed, null, DigitReader(), kind: DocKind.outgoing);
    expect(r.doubts, contains('subject'));
    // ترجع من الحفظ مربوطة
    final back = Zone.fromJson(taught.zone('issue')!.toJson());
    expect(back.key, 'issue');
    expect(back.off, taught.zone('issue')!.off);
    // صفحة بلا ولا كلمة: يبقى الشكل المتعلّم مثل ما هو
    expect(placeLayout(taught, PageScan({}, 1000, 1400, null)).zone('subject'), isNotNull);
  });

  test('اسم الوحدة التلقائي: السطر فوق «العدد» بعموده، مو الشعار ولا السطر بين قوسين', () async {
    if (tesseract == null) return;
    final engine = ProcessTesseract(tesseract!, 'assets/tessdata');
    final page = await letter(
        issueVisual: '٨١٢/٢/٤٥', dateVisual: '٢٠٢٦/١٢/٢٢', subject: 'نقل مراتب', header: ['(الحركات)', 'كتيبة الاختبار الثانية', 'مقر'], logo: true);
    File('${out.path}/letter_logo.png').writeAsBytesSync(img.encodePng(page));
    final lay = await autoLayout(page, engine, kind: DocKind.outgoing);
    final u = lay?.zone('unit');
    expect(u, isNotNull, reason: '${lay?.zones.map((z) => z.field)}');
    expect(u!.r, lessThan(250 / 595), reason: 'ما يوصل للشعار (يبدي من 250)');
    final t = await readZoneText(page, u, engine, DigitReader());
    expect(t, contains('كتيبة'), reason: 'انقرى: $t');
  });

  test('ترويسة أطول بالكتاب الثاني: المواضع تمشي ويا «العدد/التاريخ/الموضوع»', () async {
    if (tesseract == null) return;
    final engine = ProcessTesseract(tesseract!, 'assets/tessdata');
    final s = await ArchiveStore.open(Directory.systemTemp.createTempSync('shift'));
    seedDigits(s, [for (final (a, t) in digitSeedAssets) (File(a).readAsBytesSync(), t)]);
    final digits = digitsOf(s);
    final a = await letter(issueVisual: '٨١٢/٢/٤٥', dateVisual: '٢٠٢٦/١٢/٢٢', subject: 'نقل مراتب', header: ['(مكتب الادارة)', 'كتيبة الاختبار الثانية']);
    final scanA = await scanPage(a, engine, kind: DocKind.outgoing);
    expect(scanA.keys.keys, containsAll(['issue', 'date', 'subject']));
    // المستخدم علّم التاريخ بيده على الكتاب الأول ← ينربط بكلمة «التاريخ»
    final taught = anchorLayout(
        DocLayout(id: 't', kind: DocKind.outgoing, name: 'ش', zones: [
          Zone('date', 50 / 595, 176 / 842, 158 / 595, 208 / 842),
          ...scanA.layout!.zones.where((z) => z.field != 'date'),
        ]),
        scanA);
    final b = await letter(
        issueVisual: '٨١٢/٢/٤٥',
        dateVisual: '٢٠٢٦/١٢/٢٥',
        subject: 'نشر ضيفية',
        dy: 70,
        header: ['(الحركات)', 'كتيبة الاختبار الثانية', 'مقر', 'لواء الاختبار السابع'],
        logo: true);
    File('${out.path}/letter_shift.png').writeAsBytesSync(img.encodePng(b));
    final scanB = await scanPage(b, engine, kind: DocKind.outgoing);
    final placed = placeLayout(taught, scanB);
    final date = placed.zone('date')!;
    expect(date.t, closeTo((176 + 70) / 842, 10 / 842), reason: 'نزل ٧٠ نقطة ويا كلمة التاريخ');
    expect(await readZoneText(b, date, engine, digits), contains('٢٠٢٦'));
    expect(await readZoneText(b, placed.zone('subject')!, engine, digits), contains('ضيفية'));
    // شكل قديم بمكان ثابت (بدون ربط): ينبدل بالتلقائي بهالكتاب
    final legacy = placeLayout(layout, scanB);
    expect(legacy.zone('date')!.t, greaterThan(220 / 842));
    final unit = placed.zone('unit');
    expect(unit, isNotNull);
    expect(await readZoneText(b, unit!, engine, digits), contains('كتيبة'));
  });
}

