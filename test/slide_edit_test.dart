import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:nexa/core/convert/office_convert.dart';
import 'package:nexa/core/excel/excel_chart.dart' show ChartKind;
import 'package:nexa/core/pptx/new_deck.dart';
import 'package:nexa/core/pptx/pptx_pkg.dart';
import 'package:nexa/core/pptx/slide_edit.dart';
import 'package:nexa/core/pptx/slide_model.dart';
import 'package:nexa/core/word/docx_pkg.dart' show child, elems;
import 'package:xml/xml.dart';

/// التعديل على شرائح حقيقية، ثم الحفظ وإعادة القراءة. الملفات الناتجة تُفتح أيضاً بـ python-pptx وLibreOffice.
void main() {
  final out = Directory('build/test_out/responsive')..createSync(recursive: true);
  Uint8List fx(String n) => File('test/fixtures/$n').readAsBytesSync();
  final png = img.encodePng(img.fill(img.Image(width: 80, height: 40), color: img.ColorRgb8(200, 60, 60)));

  XmlElement body(String paras) => pEl('<p:txBody><a:bodyPr/><a:lstStyle/>$paras</p:txBody>');
  /// كل بادئة مستعملة معرّفة: قارئ XML الصارم في بوربوينت يرفض غير ذلك.
  void wellFormed(Uint8List b) {
    final p = PptxPkg(b);
    for (final k in p.parts.keys.where((k) => k.endsWith('.xml') || k.endsWith('.rels'))) {
      void walk(XmlElement e, Set<String> known) {
        final now = {...known, for (final a in e.attributes) if (a.name.prefix == 'xmlns') a.name.local};
        for (final n in [e.name.prefix, for (final a in e.attributes) a.name.prefix]) {
          expect(n == null || n == 'xmlns' || n == 'xml' || now.contains(n), isTrue, reason: '$k: البادئة $n في ${e.name.qualified}');
        }
        for (final c in e.childElements) {
          walk(c, now);
        }
      }

      walk(p.xml(k)!.rootElement, const {});
    }
  }

  String runs(XmlElement b) => [for (final p in b.childElements.where((e) => e.localName == 'p')) [for (final r in p.childElements.where((e) => const {'r', 'br', 'fld'}.contains(e.localName))) '${child(r, 'rPr')?.getAttribute('b') == '1' ? '*' : ''}${child(r, 't')?.innerText ?? '↵'}'].join('|')].join('¶');
  XmlElement two() => body('<a:p><a:pPr algn="r" rtl="1"/><a:r><a:rPr b="1"/><a:t>عنوان</a:t></a:r><a:r><a:rPr/><a:t> عادي</a:t></a:r></a:p><a:p><a:r><a:rPr/><a:t>الثانية</a:t></a:r></a:p>');

  test('النص: كتابة وحذف ودمج فقرات وتقسيمها، والتنسيق يبقى لكل كلمة', () {
    var b = two();
    expect(bodyText(b), 'عنوان عادي\nالثانية');
    replaceBodyText(b, 'عنوانين عادي\nالثانية');
    expect(runs(b), '*عنوانين| عادي¶الثانية', reason: 'الجديد يأخذ تنسيق ما قبله');
    replaceBodyText(b, 'عنوانين\n عادي\nالثانية');
    expect(runs(b), '*عنوانين¶ عادي¶الثانية');
    expect(b.childElements.where((e) => e.localName == 'p').elementAt(1).childElements.first.getAttribute('rtl'), '1', reason: 'الفقرة الجديدة بخصائص الأولى');
    replaceBodyText(b, 'عنوانين عادي\nالثانية');
    replaceBodyText(b, 'عنوانينالثانية');
    expect(runs(b), '*عنوانين|الثانية', reason: 'حذف يعبر فقرتين يدمجهما');
    replaceBodyText(b, '');
    expect(b.childElements.where((e) => e.localName == 'p').length, 1);
    replaceBodyText(b, 'من جديد');
    expect(bodyText(b), 'من جديد');
    b = two();
    replaceBodyText(b, 'عنوان\u2028 عادي\nالثانية');
    expect(runs(b), '*عنوان|*↵| عادي¶الثانية');
    b = two();
    replaceBodyText(b, 'أول\nثاني\nثالث\n');
    expect(bodyText(b), 'أول\nثاني\nثالث\n');
    // كل تعديل ممكن بين نصين: النتيجة هي المكتوب بالضبط
    const t = ['', 'أ', 'أ\nب', '\n', '\n\n', 'أبج\n\nده', 'ج\nأ\u2028ب', 'أبج', 'بج\nده\n'];
    for (final x in t) {
      for (final y in t) {
        final z = two();
        replaceBodyText(z, x);
        expect(bodyText(z), x);
        replaceBodyText(z, y);
        expect(bodyText(z), y, reason: '«$x» ← «$y»');
      }
    }
  });

  test('التنسيق على جزء من النص، والفقرات، والقوائم', () {
    final b = two();
    styleBody(b, 3, 8, (r) => r.setAttribute('i', '1'));
    expect(bodyText(b), 'عنوان عادي\nالثانية');
    expect([for (final r in elems(b, 'r')) (child(r, 't')!.innerText, child(r, 'rPr')!.getAttribute('i') == '1')], [('عنو', false), ('ان', true), (' عا', true), ('دي', false), ('الثانية', false)]);
    styleBody(b, 0, 0, (r) => runColor(r, 'C00000'));
    expect(elems(b, 'solidFill').length, elems(b, 'rPr').length + elems(b, 'endParaRPr').length);
    parasBody(b, 12, 12, (p) => paraBullet(p, '#arabicPeriod'));
    expect(elems(b, 'buAutoNum').length, 1);
    parasBody(b, 0, 99, (p) => paraBullet(p, '•'));
    expect((elems(b, 'buAutoNum').length, elems(b, 'buChar').length), (0, 2));
    parasBody(b, 0, 99, (p) => paraSpacing(p, line: 1.5, before: 6, after: 3));
    final p = elems(b, 'pPr').first;
    expect([for (final e in p.childElements) e.localName], ['lnSpc', 'spcBef', 'spcAft', 'buFont', 'buChar'], reason: 'ترتيب العناصر كما يتطلبه بوربوينت');
  });

  test('عرض جديد: القالب كامل، وكل الإدراجات والتصميم والانتقالات والحركات تبقى بعد الحفظ', () {
    var pkg = PptxPkg(newDeck());
    expect(pkg.layouts.length, 9);
    String path() => pkg.slides[0].path;
    XmlElement slide() => pkg.xml(path())!.rootElement;
    var s = SlideReader(pkg).read(0);
    final title = s.shapes.firstWhere((x) => x.ph == 'ctrTitle');
    replaceBodyText(child(title.el, 'txBody')!, 'عرض تجريبي');
    pkg.addSlide(pkg.layouts[1].$1, 1);
    s = SlideReader(pkg).read(1);
    final bodyEl = s.shapes.firstWhere((x) => x.ph == null && x.phIdx == '1' || x.ph == 'obj' || x.ph == 'body').el;
    replaceBodyText(child(bodyEl, 'txBody')!, 'نقطة أولى\nنقطة ثانية');
    s = SlideReader(pkg).read(1);
    final tx = s.shapes.firstWhere((x) => x.el == bodyEl).text!;
    expect((tx.paras.first.rtl, tx.paras.first.align, tx.paras.first.bullet, tx.paras.first.runs.single.size), (true, 'r', '•', 28));

    pkg.addSlide(pkg.layouts[6].$1, 2);
    final p3 = pkg.slides[2].path, r3 = pkg.xml(p3)!.rootElement;
    final rect = addShape(r3, 'roundRect', const PBox(60, 60, 200, 90), text: 'شكل', fill: 'F2C14E', line: '7F6000');
    setShadow(rect, true);
    final box = addShape(r3, 'rect', const PBox(300, 60, 260, 40), text: 'مربع نص', textBox: true);
    final line = addLine(r3, 600, 60, 800, 160, arrow: true, color: 'C00000');
    final pic = addPicture(pkg, p3, png, box: const PBox(60, 200, 160, 80));
    cropPicture(pic, (0.1, 0, 0.1, 0));
    final table = addTable(r3, [['القسم', 'العدد'], ['الإدارة', '12']], const PBox(300, 200, 260, 80));
    final chart = addChartShape(pkg, p3, ChartKind.column, [['الشهر', 'العدد'], ['1', '10'], ['2', '20']], 'رسم', const PBox(600, 200, 300, 220));
    expect([for (final x in SlideReader(pkg).read(2).shapes.where((x) => !x.fixed)) x.kind], [PKind.shape, PKind.shape, PKind.line, PKind.picture, PKind.table, PKind.chart]);
    setBox(rect, const PBox(80, 70, 220, 100, rot: 15));
    setFill(rect, '4472C4', to: 'FFFFFF', angle: 45);
    setOutline(box, '7F7F7F', width: 1.5, dash: 'dash');
    orderShape(rect, 'front');
    var l = SlideReader(pkg).read(2).shapes.where((x) => !x.fixed).toList();
    expect(l.last.el, rect);
    expect((l.last.box.x, l.last.box.rot, l.last.fill!.stops.length, l.last.shadow), (80, 15, 2, true));
    expect(l.firstWhere((x) => x.el == line).line!.tail, 'triangle');
    expect(l.firstWhere((x) => x.el == pic).crop.$1, closeTo(0.1, 0.001));
    final copy = copyShape(pkg, p3, pic, path());
    expect(SlideReader(pkg).read(0).shapes.firstWhere((x) => x.el == copy).image, isNotNull, reason: 'الصورة المنسوخة لشريحة أخرى تتبعها صورتها');
    final g = groupShapes(r3, l.where((x) => x.el == box || x.el == rect).toList());
    l = SlideReader(pkg).read(2).shapes.where((x) => !x.fixed).toList();
    final gs = l.firstWhere((x) => x.el == g);
    expect((gs.children.length, gs.box.x), (2, 80));
    ungroup(gs);
    l = SlideReader(pkg).read(2).shapes.where((x) => !x.fixed).toList();
    expect(l.firstWhere((x) => x.el == rect).box.x, closeTo(80, 0.01));

    // الجدول
    tableRowAdd(table, 1, below: true);
    tableColAdd(table, 1, after: true);
    PTable t() => SlideReader(pkg).read(2).shapes.firstWhere((x) => x.el == table).table!;
    expect((t().rows.length, t().cols.length, t().cols.reduce((a, b) => a + b).round()), (3, 3, 260));
    tableCellMerge(table, 0, 0, down: false);
    expect((t().rows[0][0].span, t().rows[0][1].covered), (2, true));
    expect(t().rows[0][0].text.paras.map((p) => p.text), ['القسم', 'العدد']);
    expect(() => tableColDel(table, 0), throwsFormatException);
    tableCellSplit(table, 0, 0);
    tableCellMerge(table, 1, 0, down: true);
    expect(t().rows[1][0].rows, 2);
    tableCellSplit(table, 1, 0);
    tableRowDel(table, 2);
    tableColDel(table, 2);
    cellFill(t().rows[1][1].el, 'FFE699');
    tableStyle(table, id: slideTableStyles[1].$1, total: true);
    expect((t().rows.length, t().cols.length, t().rows[1][1].fill!.color!.hex), (2, 2, 'FFE699'));

    setBackground(pkg, p3, hex: 'DDEBF7', to: 'FFFFFF');
    setTransition(r3, 'push', speed: 'slow', after: 5);
    expect(transitionOf(r3), ('push', 'slow', 5.0));
    final ids = [for (final x in [rect, chart]) int.parse(elems(x, 'cNvPr').first.getAttribute('id')!)];
    setAnims(r3, [SlideAnim(ids[0], 'fly'), SlideAnim(ids[1], 'fade', click: false, seconds: 1)]);
    expect([for (final a in animsOf(r3)) (a.shape, a.effect, a.click, a.seconds)], [(ids[0], 'fly', true, 0.5), (ids[1], 'fade', false, 1.0)]);
    setSlideFooter(pkg, p3, number: true, date: '2026/12/31', footer: 'دائرة تجريبية');
    expect(SlideReader(pkg).read(2).shapes.where((x) => const {'dt', 'ftr', 'sldNum'}.contains(x.ph)).map((x) => x.text!.paras.first.text), ['2026/12/31', 'دائرة تجريبية', '3']);
    applySlideTheme(pkg, slideThemes[2].$2, slideThemes[2].$3);
    expect(SlideReader(pkg).read(1).background.color!.hex, slideThemes[2].$2[1]);
    expect(replaceInSlides(pkg, 'نقطة', 'فقرة'), 2);

    final before = pkg.freeze();
    pkg.removeSlide(1);
    expect(pkg.slides.length, 2);
    pkg.thaw(before);
    expect((pkg.slides.length, bodyText(elems(pkg.xml(pkg.slides[1].path)!, 'txBody').last)), (3, 'فقرة أولى\nفقرة ثانية'));
    expect(slidesOutline(pkg), allOf(contains('عرض تجريبي'), contains('• فقرة أولى'), contains('الإدارة\t12')));
    final b = pkg.save();
    wellFormed(b);
    File('${out.path}/ps_edit.pptx').writeAsBytesSync(b);
    pkg = PptxPkg(b);
    expect(utf8.decode(pkg.parts[pkg.slides[2].path]!).indexOf('<p:transition'), lessThan(utf8.decode(pkg.parts[pkg.slides[2].path]!).indexOf('<p:timing')));
    expect(slide().localName, 'sld');
  });

  test('دمج العروض واستخراج شرائح، وبقالب كل ملف أو بقالب واحد', () {
    final look = fx('slides_look.pptx'), mine = newDeck();
    for (final keep in [true, false]) {
      final b = mergeDecks([mine, look, look], keepLook: keep), pkg = PptxPkg(b), rd = SlideReader(pkg), src = SlideReader(PptxPkg(look));
      File('${out.path}/ps_merge_$keep.pptx').writeAsBytesSync(b);
      wellFormed(b);
      expect(pkg.slides.length, 13);
      expect(elems(pkg.pres, 'sldMasterId').length, keep ? 3 : 1);
      for (var i = 0; i < 6; i++) {
        final a = rd.read(i + 1).shapes.where((s) => !s.fixed).toList(), c = src.read(i).shapes.where((s) => !s.fixed).toList();
        expect([for (final s in a) s.kind], [for (final s in c) s.kind], reason: 'شريحة $i');
        if (keep) expect([for (final s in a) s.box.x], [for (final s in c) s.box.x]);
      }
      expect(pkg.notesText(2), contains('ابدأ بالمحور الأول'));
      final ids = [for (final m in elems(pkg.pres, 'sldMasterId')) m.getAttribute('id'), for (final p in pkg.parts.keys.where((k) => k.startsWith('ppt/slideMasters/slide'))) for (final l in elems(pkg.xml(p)!, 'sldLayoutId')) l.getAttribute('id')];
      expect(ids.toSet().length, ids.length, reason: 'معرّفات القوالب والتخطيطات لا تتكرر');
    }
    final e = PptxPkg(extractSlides(look, [4, 1]));
    expect(e.slides.length, 2);
    expect(SlideReader(e).read(1).shapes.where((s) => s.chart != null).length, 2);
  });

  test('تعليقات، وروابط، وحقول، وحفظ كعرض أو قالب', () {
    final pkg = PptxPkg(fx('slides_look.pptx')), p = pkg.slides[1].path;
    addSlideComment(pkg, p, 'مراجع', 'راجع الأرقام');
    addSlideComment(pkg, p, 'مراجع', 'والعنوان');
    final b = elems(pkg.xml(p)!, 'txBody').first;
    insertField(b, 5, 'slidenum', '2');
    expect(bodyText(b), 'محاور$fieldChar العمل');
    replaceBodyText(b, 'محاور$fieldChar العمل الجديد');
    expect(elems(b, 'fld').length, 1);
    linkRuns(pkg, p, b, 0, 5, 'https://example.com');
    var again = PptxPkg(saveDeckAs(pkg, 'ppsx'));
    expect(again.typeOf(again.main), contains('slideshow'));
    again = PptxPkg(saveDeckAs(again, 'pptx'));
    expect(again.typeOf(again.main), contains('presentation.main'));
    expect([for (final c in slideComments(again, again.slides[1].path)) (c.author, c.text)], [('مراجع', 'راجع الأرقام'), ('مراجع', 'والعنوان')]);
    final runs = SlideReader(again).read(1).shapes.first.text!.paras.first.runs;
    expect((runs.first.link, runs.first.text, runs[1].text), ('https://example.com', 'محاور', '2'));
    File('${out.path}/ps_notes.pptx').writeAsBytesSync(again.save());
  });

  test('ما يطلعه المحوّل: قالب كامل والعنوان خانة عنوان', () {
    final b = linesToPptx('تقرير', ['سطر أول', 'سطر ثانٍ']);
    File('${out.path}/ps_lines.pptx').writeAsBytesSync(b);
    final pkg = PptxPkg(b);
    expect(pkg.layouts.length, 9);
    expect([for (final i in [0, 1]) SlideReader(pkg).read(i).shapes.where((s) => !s.fixed).first.ph], ['ctrTitle', 'title']);
    pkg.addSlide(pkg.layouts.first.$1, 1);
    expect(pkg.slides.length, 3);
    expect(fx('sample.pptx'), isNotEmpty);
  });
}
