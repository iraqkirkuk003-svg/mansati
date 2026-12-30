import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/excel/excel_chart.dart' show ChartKind;
import 'package:nexa/core/word/docx_model.dart';
import 'package:nexa/core/word/docx_pkg.dart';
import 'package:nexa/core/word/word_compose.dart';
import 'package:nexa/core/word/word_export.dart';
import 'package:nexa/core/word/word_ops.dart';
import 'package:nexa/core/word/word_pdf.dart';
import 'package:xml/xml.dart' show XmlElement;

/// أوامر وورد على الملف نفسه: كل أمر يُطبَّق على ملف، يُحفظ، ويُقرأ من جديد. النواتج في build/test_out/responsive للفحص بـ LibreOffice.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final look = File('test/fixtures/word_look.docx').readAsBytesSync();
  final out = Directory('build/test_out/responsive')..createSync(recursive: true);

  DocxPkg op(Uint8List b, void Function(DocxPkg p) f, [String? name]) {
    final p = DocxPkg(b);
    f(p);
    final s = p.save();
    if (name != null) File('${out.path}/wo_$name.docx').writeAsBytesSync(s);
    return DocxPkg(s);
  }

  Uint8List simple(List<String> lines) => buildComposedDocx(WDocSpec(blocks: [for (final l in lines) WPara(l)]));
  List<String> texts(DocxPkg p) => [for (final e in p.body.childElements) if (e.localName == 'p') paraText(e)];

  test('إعداد الصفحة والأقسام والأعمدة والترقيم', () {
    var p = op(look, (p) {
      for (final s in allSections(p)) {
        PageSetup.of(s).copyWith(top: 3, left: 1.5, columns: 2, gap: 1, line: true, vAlign: 'center').write(s);
      }
    }, 'page');
    for (final s in elems(p.body, 'sectPr')) {
      final x = PageSetup.of(s);
      expect([x.top, x.left, x.columns, x.gap, x.line, x.vAlign], [closeTo(3, 0.01), closeTo(1.5, 0.01), 2, closeTo(1, 0.01), true, 'center']);
    }
    expect(() => const PageSetup(left: 12, right: 12).write(allSections(DocxPkg(look)).first), throwsFormatException);
    final src = simple(['أولى', 'ثانية', 'ثالثة', 'رابعة']);
    p = op(src, (p) => insertSection(p, 1, 'nextPage'), 'section');
    expect(elems(p.body, 'sectPr').length, 2);
    expect(wAttr(child(elems(p.body, 'sectPr').last, 'type')!, 'val'), 'nextPage');
    p = op(src, (p) => columnsFor(p, 1, 2, 3, 0.8, true), 'cols');
    expect([for (final s in elems(p.body, 'sectPr')) PageSetup.of(s).columns], [1, 3, 1]);
    expect(texts(p).where((t) => t.isNotEmpty), ['أولى', 'ثانية', 'ثالثة', 'رابعة']);
    p = op(src, (p) {
      final s = sectionOf(p, 0);
      pageNumbering(s, start: 5, fmt: 'arabicAlpha');
      lineNumbers(s, 5);
    });
    final s = sectionOf(p, 0);
    expect((wAttr(child(s, 'pgNumType')!, 'start'), wAttr(child(s, 'lnNumType')!, 'countBy')), ('5', '5'));
  });

  test('الرأس والتذييل: يُكتبان ويُقرآن ويُعدّلان، ومعهما العلامة المائية ولون الصفحة', () {
    const h = HeadFoot(start: 'دائرة تجريبية', center: 'تقرير', end: '{date}', size: 9, bold: true, line: true), f = HeadFoot(center: 'صفحة {n} من {total}');
    var p = op(simple(['نص']), (p) => setHeadFoot(p, header: h, footer: f, skipFirst: true, rtl: true), 'header');
    final a = readHeadFoot(p, true), b = readHeadFoot(p, false);
    expect((a.start, a.center, a.end, a.size, a.bold, a.line), ('دائرة تجريبية', 'تقرير', dateText(DateTime.now()), 9.0, true, true));
    expect(b.center, 'صفحة {n} من {total}');
    expect(PageSetup.of(sectionOf(p, 0)).firstDiffers, isTrue);
    p = op(p.save(), (p) => setWatermark(p, 'سري', color: 'FF0000'), 'water');
    expect(watermarkText(p), 'سري');
    expect(readHeadFoot(p, true).start, 'دائرة تجريبية', reason: 'الرأس بقي مع العلامة');
    // تعديل الرأس لا يمحو العلامة
    p = op(p.save(), (p) => setHeadFoot(p, header: const HeadFoot(center: 'جديد'), rtl: true));
    expect((watermarkText(p), readHeadFoot(p, true).center), ('سري', 'جديد'));
    p = op(p.save(), (p) => setWatermark(p, ''));
    expect(watermarkText(p), isNull);
    p = op(look, (p) => setWatermark(p, 'مسودة'), 'water_look');
    expect(watermarkText(p), 'مسودة');
    p = op(p.save(), (p) => setPageColor(p, 'FFF8E1'), 'color');
    expect(pageColorOf(p), 'FFF8E1');
    expect(pageColorOf(op(p.save(), (p) => setPageColor(p, null))), isNull);
  });

  test('السمة والأنماط: خط ولون وتباعد، نمط جديد، وتحديث نمط', () {
    var p = op(look, (p) => setDocTheme(p, font: 'Tahoma', headingColor: '375623', size: 13, line: 1.3, after: 6), 'theme');
    var d = WordDoc.parse(p.save());
    expect([d.styleLook(null).font, d.styleLook(null).size, d.styleLook('Heading1').color, d.paraLook(null).p.line, d.paraLook(null).p.after], ['Tahoma', 13.0, '375623', closeTo(1.3, 0.01), 6.0]);
    String id = '';
    p = op(look, (p) => id = newStyle(p, 'عنوان خاص', const RStyle(bold: true, size: 17, color: 'C00000'), const PStyle(align: PAlign.center, before: 4)));
    d = WordDoc.parse(p.save());
    expect(d.styleNames.map((x) => x.$2), contains('عنوان خاص'));
    expect((d.styleLook(id).bold, d.styleLook(id).size, d.paraLook(id).p.align), (true, 17.0, PAlign.center));
    p = op(p.save(), (p) => updateStyle(p, id, const RStyle(size: 20), const PStyle(align: PAlign.end)));
    d = WordDoc.parse(p.save());
    expect((d.styleLook(id).bold, d.styleLook(id).size, d.paraLook(id).p.align), (false, 20.0, PAlign.end));
  });

  test('الحواشي والإشارات والتعليقات: إضافة وتعديل وحذف', () {
    final d = WordDoc.parse(simple(['نص فيه حاشية', 'فقرة ثانية']));
    final p0 = d.blocks.first as EPara;
    p0
      ..segs = [...sliceSegs(p0, 0, 3), RSeg(objChar, const RStyle(), obj: addNote(d.pkg, 'شرح أول')), ...sliceSegs(p0, 3, 99), RSeg(objChar, const RStyle(), obj: addNote(d.pkg, 'ختام', end: true))]
      ..dirty = true;
    var p = op(d.save(), (_) {}, 'notes');
    expect([for (final n in notesOf(p)) (n.end, n.text)], [(false, 'شرح أول'), (true, 'ختام')]);
    p = op(p.save(), (p) => editNote(p, notesOf(p).first, 'شرح معدّل'));
    expect(notesOf(p).first.text, 'شرح معدّل');
    p = op(p.save(), (p) => editNote(p, notesOf(p).first, null));
    expect([for (final n in notesOf(p)) n.text], ['ختام']);
    p = op(p.save(), (p) => addBookmark(p, 1, 'موضع 1'));
    expect(bookmarksOf(p), ['موضع_1']);
    expect(() => addBookmark(p, 0, 'موضع 1'), throwsFormatException);
    expect(() => addBookmark(p, 0, '1x'), throwsFormatException);

    final e = WordDoc.parse(simple(['هذه جملة للتعليق عليها']));
    final q = e.blocks.first as EPara;
    final (s, end) = addComment(e.pkg, 'عباس', 'راجع هذه الكلمة');
    final el = e.paraEl(q, marks: {4: [s], 8: end});
    e.blocks[0] = WordDoc.readPara(el);
    p = op(e.save(), (_) {}, 'comment');
    final c = commentsOf(p).single;
    expect((c.author, c.text, c.about, c.block), ('عباس', 'راجع هذه الكلمة', 'جملة', 0));
    expect(texts(p).first, 'هذه جملة للتعليق عليها');
    // تعديل الفقرة بعد التعليق يبقيه
    final g = WordDoc.parse(p.save()), gp = g.blocks.first as EPara;
    applyTextChange(gp, gp.text, '${gp.text} الآن');
    expect(commentsOf(DocxPkg(g.save())).single.text, 'راجع هذه الكلمة');
    p = op(p.save(), (p) => editComment(p, c.id, 'سطر\nوسطر'));
    expect(commentsOf(p).single.text, 'سطر\nوسطر');
    p = op(p.save(), (p) => editComment(p, null, null));
    expect(commentsOf(p), isEmpty);
    expect(elems(p.body, 'commentRangeStart'), isEmpty);
  });

  test('التعقّب: كلمات وفقرات مضافة ومحذوفة، والقبول والرفض يرجعان النص الصحيح', () {
    final before = ['المقدمة هنا', 'الراتب خمسون ألف دينار فقط', 'سطر يُحذف', 'الخاتمة'], after = ['المقدمة هنا', 'الراتب ستون ألف دينار عراقي فقط', 'الخاتمة', 'توقيع جديد'];
    final a = simple(before), d = WordDoc.parse(a);
    applyTextChange(d.blocks[1] as EPara, before[1], after[1]);
    d.blocks.removeAt(2);
    d.blocks.insert(3, EPara([RSeg('توقيع جديد', const RStyle())], const PStyle())..dirty = true);
    final now = DocxPkg(d.save());
    expect(markChanges(DocxPkg(a), now, 'عباس'), 0);
    final p = op(now.save(), (_) {}, 'track');
    final r = revisionsOf(p);
    expect(r.where((x) => x.kind == 'ins').map((x) => x.text.trim()), containsAll(['ستون', 'توقيع جديد']));
    expect(r.where((x) => x.kind == 'del').map((x) => x.text.trim()), containsAll(['خمسون', 'سطر يُحذف']));
    expect(r.every((x) => x.author == 'عباس'), isTrue);
    final yes = op(p.save(), (p) => settleRevisions(p, accept: true)), no = op(p.save(), (p) => settleRevisions(p, accept: false));
    expect(texts(yes).where((t) => t.isNotEmpty), after);
    expect(texts(no).where((t) => t.isNotEmpty), before);
    expect([...revisionsOf(yes), ...revisionsOf(no)], isEmpty);
    final t = op(a, (p) => setTracking(p, true));
    expect((isTracking(t), isTracking(op(t.save(), (p) => setTracking(p, false)))), (true, false));
  });

  test('الفهرس والتسميات: من العناوين بصفحاتها، ويتحدّث بمكانه', () async {
    Future<ByteData> font(String n) => rootBundle.load('assets/fonts/$n.ttf');
    final fonts = (regular: await font('NexaSheet-Regular'), bold: await font('NexaSheet-Bold'), fallback: await font('NotoNaskhArabic-Regular'), fallbackBold: await font('NotoNaskhArabic-Bold'));
    var r = await wordToPdf((bytes: look, fonts: fonts, arabicDigits: false));
    var p = op(look, (p) => buildToc(p, rtl: true, pageOf: (i) => r.blockPages[i]));
    r = await wordToPdf((bytes: p.save(), fonts: fonts, arabicDigits: false));
    p = op(p.save(), (p) => buildToc(p, rtl: true, pageOf: (i) => r.blockPages[i]), 'toc');
    expect(hasToc(p), isTrue);
    expect(p.body.childElements.where((e) => e.localName == 'sdt').length, 1, reason: 'التحديث بمكانه لا يضيف ثانياً');
    final lines = [for (final x in elems(p.body.childElements.first, 'p')) paraText(x)];
    expect(lines.first, 'المحتويات');
    expect(lines.any((l) => l.contains('أولاً: المقدمة') && l.trim().endsWith('1')), isTrue, reason: '$lines');
    expect(lines.any((l) => l.contains('صفحة أفقية بحدود') && l.trim().endsWith('${r.pages}')), isTrue, reason: '$lines');
    final res = await wordToPdf((bytes: p.save(), fonts: fonts, arabicDigits: false));
    File('${out.path}/wo_toc.pdf').writeAsBytesSync(res.pdf);
    expect(() => op(simple(['بلا عناوين']), (p) => buildToc(p, rtl: true, pageOf: (_) => 1)), throwsFormatException);

    p = op(look, (p) {
      p.body.children.insert(3, captionPara('شكل', 9, 'الأول', true));
      p.body.children.insert(5, captionPara('شكل', 9, 'الثاني', true));
      p.body.children.insert(6, captionPara('جدول', 9, 'جدولي', true));
      renumberCaptions(p);
    }, 'caption');
    expect(texts(p).where((t) => t.startsWith('شكل') || t.startsWith('جدول ')), ['شكل 1: الأول', 'شكل 2: الثاني', 'جدول 1: جدولي']);
    p = op(p.save(), (p) => buildToc(p, caption: 'شكل', title: 'الأشكال', rtl: true, pageOf: (_) => 1));
    expect([for (final x in elems(p.body.childElements.first, 'p')) paraText(x)].where((l) => l.contains('شكل 2')).length, 1);
  });

  test('الجداول: الأنماط والحدود والدمج والتقسيم والعناوين المتكررة', () {
    final b = buildComposedDocx(const WDocSpec(blocks: [
      WTable([['الاسم', 'العدد', 'السعر'], ['قلم', '3', '250'], ['دفتر', '5', '1,000'], ['مسطرة', '2', '500']]),
    ]));
    for (final l in tableLooks) {
      final p = op(b, (p) => applyTableLook(p.body.childElements.firstWhere((e) => e.localName == 'tbl'), l.$1), 'look_${l.$1}');
      final t = WordDoc.parse(p.save()).blocks.whereType<ETable>().single;
      expect(t.rows[0][0].shade, l.$3 == 'none' ? null : l.$3, reason: l.$2);
      expect(t.rows[2][0].shade, l.$4, reason: l.$2);
    }
    XmlElement tb(DocxPkg p) => p.body.childElements.firstWhere((e) => e.localName == 'tbl');
    var p = op(b, (p) {
      headerRows(tb(p), 1);
      rowsWhole(tb(p), true);
      tableFit(tb(p), fit: 'window', align: 'center', rtl: false);
      cellVAlign(elems(tb(p), 'tc').elementAt(4), 'center');
      cellDirection(elems(tb(p), 'tc').elementAt(5), 'btLr');
      rowHeight(tableRows(tb(p))[1], 2);
      cellBorders(elems(tb(p), 'tc').elementAt(4), {'bottom'}, style: 'double', sz: 12, color: 'FF0000');
    }, 'table');
    expect(headerRowsOf(tb(p)), 1);
    expect(WordDoc.parse(p.save()).blocks.whereType<ETable>().single.rtl, isFalse);
    expect(wAttr(elems(tb(p), 'vAlign').last, 'val'), 'center');

    final d = WordDoc.parse(b), t = d.blocks.whereType<ETable>().single;
    expect(mergeProblem(t, 0, 2, down: false), isNotNull);
    tableMerge(t, 1, 0, down: true);
    expect(t.rows[1][0].paras.map((p) => p.text), ['قلم', 'دفتر']);
    tableMerge(t, 1, 0, down: true);
    expect(mergeProblem(t, 1, 0, down: true), isNotNull, reason: 'آخر صف');
    expect([for (final r in t.rows) r[0].vMerge], [null, 'restart', 'continue', 'continue']);
    tableUnmerge(t, 1, 0);
    expect(t.rows.every((r) => r[0].vMerge == null), isTrue);
    tableMerge(t, 0, 0, down: false);
    expect((t.rows[0][0].span, t.rows[0].length, t.cols), (2, 2, 3));
    tableUnmerge(t, 0, 0);
    expect((t.rows[0][0].span, t.rows[0].length), (1, 3));
    tableSplit(t, 2, 1, 3);
    expect((t.cols, t.rows[2].length, t.rows[1][1].span), (5, 5, 3));
    p = op(d.save(), (_) {}, 'split');
    final again = WordDoc.parse(p.save()).blocks.whereType<ETable>().single;
    expect((again.cols, again.rows[2].length, again.rows[1][1].span), (5, 5, 3));
  });

  test('الحماية والخصائص والرسم البياني', () {
    var p = op(simple(['نص']), (p) {
      setProtection(p, 'readOnly');
      setProps(p, {'title': 'عنوان <1>', 'creator': 'عباس', 'keywords': 'أ, ب'});
    }, 'props');
    expect(protectionOf(p), 'readOnly');
    expect((propsOf(p)['title'], propsOf(p)['creator'], propsOf(p)['keywords']), ('عنوان <1>', 'عباس', 'أ, ب'));
    expect(protectionOf(op(p.save(), (p) => setProtection(p, null))), isNull);
    for (final k in ChartKind.values) {
      p = op(simple(['قبل']), (p) => p.body.children.insert(1, chartPara(p, k, const [['الشهر', 'بيع', 'شراء'], ['كانون', '1,200', '80'], ['شباط', '150', '95'], ['آذار', '90', '60']], 'حركة الأشهر')), 'chart_${k.name}');
      expect(p.has('word/charts/chart1.xml'), isTrue);
      expect(utf8.decode(p.parts['word/charts/chart1.xml']!), contains('<c:v>1200</c:v>'));
      expect(p.parts.keys.where((x) => x.startsWith('word/embeddings/')).length, 1);
    }
    expect(() => chartPara(DocxPkg(simple(['x'])), ChartKind.pie, const [['أ', 'ب'], ['ج', 'نص']], ''), throwsFormatException);
  });

  test('الحفظ بصيغ أخرى: HTML و RTF ونص وقالب', () {
    final d = WordDoc.parse(look);
    final html = wordToHtml(d, 'تجربة & <اختبار>');
    File('${out.path}/wo_export.html').writeAsStringSync(html);
    expect(html, contains('<title>تجربة &amp; &lt;اختبار&gt;</title>'));
    expect(html, contains('<h1'));
    expect(html, contains('rowspan="3"'));
    expect(html, contains('colspan="2"'));
    expect(html, contains('data:image/png;base64,'));
    expect(html, contains('dir="rtl"'));
    final rtf = latin1.decode(wordToRtf(d));
    File('${out.path}/wo_export.rtf').writeAsStringSync(rtf);
    expect('{'.allMatches(rtf).length - r'\{'.allMatches(rtf).length, '}'.allMatches(rtf).length - r'\}'.allMatches(rtf).length);
    expect(rtf, contains(r'\trowd'));
    final txt = wordToText(d);
    expect(txt, contains('1. البند الأول من القائمة'));
    expect(txt, contains('سعد حسن علي\tالإدارة'));
    expect(utf8.decode(DocxPkg(wordToTemplate(look)).parts['[Content_Types].xml']!), contains('wordprocessingml.template.main+xml'));
  });

  test('عمليات النص والقوائم الحقيقية', () {
    final d = WordDoc.parse(simple(['أ', 'ب', 'ج', 'د', 'هـ']));
    final b = d.blocks.whereType<EPara>().toList();
    for (final (i, l) in const [(0, PList.number), (1, PList.number), (2, PList.multi), (3, PList.multi), (4, PList.alpha)]) {
      b[i]
        ..p = b[i].p.copyWith(list: l, lvl: i == 3 ? 1 : 0)
        ..dirty = true;
    }
    final q = WordDoc.parse(d.save()), m = q.markers(), l = q.blocks.whereType<EPara>().toList();
    expect([for (final p in l) m[p]?.text], ['1.', '2.', '1.', '1.1', 'أ)']);
    final id = q.restartNumbering('${PList.number.numId}', start: 7);
    l[1]
      ..p = l[1].p.copyWith(numId: id)
      ..dirty = true;
    final r = WordDoc.parse(q.save()), rm = r.markers();
    expect(rm[r.blocks[1]]?.text, '7.');
    File('${out.path}/wo_lists.docx').writeAsBytesSync(q.save());

    EPara p(String t) => EPara([RSeg(t.substring(0, 3), const RStyle(bold: true)), RSeg(t.substring(3), const RStyle())], const PStyle());
    String run(String t, String how) {
      final x = p(t);
      mapParaText(x, 0, t.length, how);
      expect(x.segs.first.style.bold, isTrue);
      return x.text;
    }

    expect(run('hello world', 'upper'), 'HELLO WORLD');
    expect(run('hello WORLD', 'title'), 'Hello World');
    expect(run('HELLO. NEXT one', 'sentence'), 'Hello. Next one');
    expect(run('رقم 45 و9', 'ar'), 'رقم ٤٥ و٩');
    expect(run('رقم ٤٥', 'en'), 'رقم 45');
    expect(run('مُحَمَّدٌ', 'tashkeel'), 'محمد');
    expect(run('أ  ب   ج', 'spaces'), 'أ ب ج');
    final s = ['10', '9', 'باء', 'ألف', '٣']..sort(compareCells);
    expect(s, ['٣', '9', '10', 'ألف', 'باء']);
    expect([linkTarget('example.com'), linkTarget('a@b.com'), linkTarget('كلام'), linkTarget('+964 770'), linkTarget('javascript:alert(1)')], ['https://example.com', 'mailto:a@b.com', null, null, null]);
    expect(countWords([p('كلمة ثانية هنا')]).words, 3);
  });

  test('المستند يبقى بقسم أخير واحد مهما تكررت عمليات الصفحة', () {
    final d = WordDoc.parse(File('test/fixtures/word_look.docx').readAsBytesSync());
    final n = elems(d.pkg.body, 'sectPr').length;
    for (var i = 0; i < 3; i++) {
      allSections(d.pkg);
      sectionOf(d.pkg, 1 << 20);
    }
    expect(elems(d.pkg.body, 'sectPr').length, n);
    expect(d.pkg.body.childElements.where((e) => e.localName == 'sectPr').length, 1);
  });
}
