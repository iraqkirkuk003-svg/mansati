import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/draw/pdf_text.dart';
import 'package:nexa/core/pptx/pptx_pkg.dart';
import 'package:nexa/core/pptx/slide_model.dart';
import 'package:nexa/core/pptx/slide_pdf.dart';

/// الشرائح بشكلها: الملف نفسه يُرسم بـ LibreOffice للمقارنة بالعين (ci/tools/make_slides_look_fixture.py).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Future<PdfFontBytes> fonts() async => (
        regular: await rootBundle.load('assets/fonts/NexaSheet-Regular.ttf'),
        bold: await rootBundle.load('assets/fonts/NexaSheet-Bold.ttf'),
        fallback: await rootBundle.load('assets/fonts/NotoNaskhArabic-Regular.ttf'),
        fallbackBold: await rootBundle.load('assets/fonts/NotoNaskhArabic-Bold.ttf'),
      );
  int pages(Uint8List b) => RegExp(r'/Type\s*/Page\b(?!s)').allMatches(String.fromCharCodes(b)).length;
  final look = File('test/fixtures/slides_look.pptx').readAsBytesSync();
  final out = Directory('build/test_out/responsive')..createSync(recursive: true);

  test('القراءة: النصوص والأشكال والجدول والرسوم وما يُورث من القالب', () {
    final pkg = PptxPkg(look), rd = SlideReader(pkg);
    expect(pkg.slides.length, 6);
    expect([for (var i = 0; i < 6; i++) pkg.hidden(i)], [false, false, false, false, false, true]);
    final a = rd.read(0), title = a.shapes.firstWhere((s) => s.ph == 'ctrTitle');
    expect(title.text!.paras.single.text, 'تقرير الإنجاز السنوي 2026');
    expect(title.text!.paras.single.runs.single.size, 44, reason: 'الحجم من القالب');
    expect(title.box.w, greaterThan(600), reason: 'المكان من التخطيط');
    expect(a.background.stops.length, 2);
    final b = rd.read(1), body = b.shapes.firstWhere((s) => s.ph == 'body');
    expect([for (final p in body.text!.paras) p.level], [0, 1, 1, 0, 1, 2]);
    expect(body.text!.paras.every((p) => p.rtl && p.align == 'r' && p.bullet != null), isTrue);
    expect(rd.read(3).shapes.firstWhere((s) => s.kind == PKind.table).table!.rows.length, 5);
    expect(rd.read(4).shapes.where((s) => s.chart != null).length, 2);
    expect(rd.read(5).shapes.firstWhere((s) => s.kind == PKind.group).children.length, 3);
    expect(pkg.notesText(1), contains('الوقت: 5 دقائق.'));
  });

  test('كل الشرائح PDF، والنشرات، والملاحظات، وملفات أخرى', () async {
    final f = await fonts();
    Future<Uint8List> run(String file, {int per = 1, bool notes = false, List<int>? only}) => slidesToPdf((bytes: File('test/fixtures/$file').readAsBytesSync(), fonts: f, arabicDigits: false, only: only, perPage: per, notes: notes, hidden: true));
    final sw = Stopwatch()..start();
    final a = await run('slides_look.pptx');
    debugPrint('6 شرائح: ${sw.elapsedMilliseconds} مللي ثانية، ${a.length ~/ 1024} KB');
    File('${out.path}/p_look.pdf').writeAsBytesSync(a);
    expect(pages(a), 6);
    final h = await run('slides_look.pptx', per: 6);
    File('${out.path}/p_handout.pdf').writeAsBytesSync(h);
    expect(pages(h), 1);
    final n = await run('slides_look.pptx', notes: true, only: [1]);
    File('${out.path}/p_notes.pdf').writeAsBytesSync(n);
    expect(pages(n), 1);
    for (final x in ['sample.pptx', 'en_slides.pptx', 'matrix_source.pptx']) {
      File('${out.path}/p_$x.pdf').writeAsBytesSync(await run(x));
    }
  });

  test('الشرائح: إضافة ونسخ وحذف ونقل وإخفاء وملاحظات وتغيير المقاس، والملف يبقى سليماً', () {
    var pkg = PptxPkg(look);
    PptxPkg again() => pkg = PptxPkg(pkg.save());
    final names = pkg.layouts.map((l) => l.$2).toList();
    expect(names, containsAll(['شريحة عنوان', 'عنوان ومحتوى', 'فارغة']));
    pkg.addSlide(pkg.layouts[1].$1, 1);
    again();
    expect(pkg.slides.length, 7);
    expect(SlideReader(pkg).read(1).shapes.where((s) => !s.fixed).map((s) => s.ph), ['title', 'body']);
    pkg.duplicate(5); // شريحة الرسوم
    again();
    expect(pkg.slides.length, 8);
    expect(SlideReader(pkg).read(6).shapes.where((s) => s.chart != null).length, 2, reason: 'الرسوم نُسخت معها');
    pkg.setNotes(0, 'ملاحظة أولى\nسطر ثانٍ');
    pkg.setNotes(2, 'تعديل');
    again();
    expect((pkg.notesText(0), pkg.notesText(2)), ('ملاحظة أولى\nسطر ثانٍ', 'تعديل'));
    pkg.moveSlide(0, 7);
    again();
    expect(SlideReader(pkg).read(7).shapes.first.text!.paras.first.text, contains('الإنجاز السنوي'));
    pkg.setHidden(0, true);
    pkg.removeSlide(1);
    again();
    expect((pkg.slides.length, pkg.hidden(0)), (7, true));
    pkg.resize(720, 540);
    again();
    expect(pkg.size, (720.0, 540.0));
    File('${out.path}/ps_ops.pptx').writeAsBytesSync(pkg.save());
  });
}
