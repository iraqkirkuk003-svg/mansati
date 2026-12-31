import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:nexa/core/word/docx_pkg.dart';
import 'package:nexa/core/word/word_ai.dart';
import 'package:nexa/core/word/word_compare.dart';
import 'package:nexa/core/word/word_compose.dart';
import 'package:nexa/core/word/word_tools.dart';
import 'package:xml/xml.dart';

import 'ooxml_check.dart';

/// أدوات وورد على ملفات حقيقية: نعيد فتح الناتج ونفحص XML ونصه. الملفات تُكتب في build/test_out/word
/// وتُفحص بعدها ببرامج مستقلة (python-docx وليبر أوفيس).
void main() {
  final out = Directory('build/test_out/word')..createSync(recursive: true);
  void save(String name, Uint8List b) => File('${out.path}/$name.docx').writeAsBytesSync(b);

  Uint8List png(int w, int h, {int seed = 1}) {
    final im = img.Image(width: w, height: h);
    for (final p in im) {
      p.setRgb((p.x * 7 + seed * 31) % 256, (p.y * 5 + seed * 17) % 256, (p.x * p.y + seed) % 256);
    }
    return img.encodePng(im);
  }

  Uint8List sample({int pages = 3}) => buildComposedDocx(WDocSpec(blocks: [
        for (var i = 0; i < pages; i++) ...[
          // ignore: prefer_const_constructors
          if (i > 0) WPageBreak(),
          WHeading('الفصل ${i + 1}'),
          WPara('هذه فقرة تجريبية في الصفحة ${i + 1} عن جرد المخازن.'),
          WList(const ['البند الأول', 'البند الثاني'], numbered: i.isOdd),
        ],
        WTable(const [
          ['الاسم', 'الرقم'],
          ['أحمد', '15'],
        ]),
        WImage(png(200, 120)),
        const WBox('ملاحظة مهمة'),
        const WLine(),
      ]));

  /// مستند بفقرة مقسمة على عدة تشغيلات بتنسيقات مختلفة.
  Uint8List runs(String bodyXml) {
    final pkg = DocxPkg(buildComposedDocx(const WDocSpec(blocks: [WPara('x')])));
    final body = pkg.body;
    final sect = body.childElements.firstWhere((e) => e.localName == 'sectPr').copy();
    body.children
      ..clear()
      ..addAll(fragment(bodyXml))
      ..add(sect);
    return pkg.save();
  }

  XmlDocument part(Uint8List b, String name) => DocxPkg(b).xml(name)!;

  /// كل مرجع r:id/r:embed في المستند له علاقة، وكل هدف علاقة موجود في الحزمة.
  void checkIntegrity(Uint8List b, String what) {
    final pkg = DocxPkg(b);
    for (final p in pkg.textParts) {
      final rels = pkg.relMap(p);
      for (final e in pkg.xml(p)!.descendants.whereType<XmlElement>()) {
        for (final a in e.attributes) {
          if (a.name.prefix == 'r' && ['id', 'embed', 'link'].contains(a.name.local)) {
            expect(rels.containsKey(a.value), isTrue, reason: '$what: $p ${a.value}');
            final (_, target, ext) = rels[a.value]!;
            if (!ext) expect(pkg.has(target.startsWith('/') ? target.substring(1) : 'word/$target'), isTrue, reason: '$what: $target');
          }
        }
      }
    }
    final docPr = [for (final e in elems(pkg.document, 'docPr')) e.getAttribute('id')];
    expect(docPr.toSet().length, docPr.length, reason: '$what: معرّفات الصور غير مكررة');
    // الملف zip صالح
    expect(ZipDecoder().decodeBytes(b).files.any((f) => f.name == '[Content_Types].xml'), isTrue);
  }

  test('إنشاء مستند: العناوين والقوائم والجدول والصورة والمربع', () {
    final b = sample();
    save('compose', b);
    checkIntegrity(b, 'compose');
    final t = docxParaTexts(b);
    expect(t, containsAll(['الفصل 1', 'البند الثاني', 'الاسم', 'أحمد', 'ملاحظة مهمة']));
    final doc = part(b, 'word/document.xml');
    expect(elems(doc, 'drawing').length, 1);
    expect(elems(doc, 'tbl').length, 1);
    expect(elems(doc, 'numId').map((e) => wAttr(e, 'val')).toSet(), {'1', '2', '3'}, reason: 'كل قائمة ترقيمها مستقل');
    expect(part(b, 'word/numbering.xml').toXmlString(), contains('startOverride'));
  });

  test('البحث والاستبدال عبر عدة تشغيلات مع بقاء التنسيق', () {
    final b = runs('<w:p><w:r><w:rPr><w:b/></w:rPr><w:t>الرقم 94</w:t></w:r><w:r><w:t>512</w:t></w:r><w:r><w:rPr><w:i/></w:rPr><w:t xml:space="preserve"> والعدد 94512 أيضاً</w:t></w:r></w:p>'
        '<w:p><w:r><w:t>Report report REPORT</w:t></w:r></w:p>');
    final (r, n) = docxFindReplace(b, '94512', '77');
    expect(n, 2);
    save('replace', r);
    checkIntegrity(r, 'replace');
    expect(docxParaTexts(r).first, 'الرقم 77 والعدد 77 أيضاً');
    final p = elems(part(r, 'word/document.xml'), 'p').first;
    final rs = elems(p, 'r').toList();
    expect(elems(rs[0], 'b').length, 1, reason: 'التشغيل الأول غامق كما هو');
    expect(rs[0].innerText, 'الرقم 77');
    expect(rs[2].innerText.contains('77'), isTrue);
    expect(elems(rs[2], 'i').length, 1);
    expect(docxCount(b, 'report', matchCase: false), 3);
    expect(docxCount(b, 'report'), 1);
    expect(docxCount(b, 'Report', wholeWord: true), 1);
    expect(docxFindReplace(b, 'rep', 'X', matchCase: false, wholeWord: true).$2, 0);
  });

  test('تنسيق المستند: الخط والحجم والتباعد والعناوين بترتيب المخطط', () {
    final r = docxApplyFormat(sample(), const DocxFormat(font: 'Times New Roman', sizePt: 14, lineSpacing: 1.5, align: ParaAlign.justify, headingSizePt: 18, headingColor: 0xFFC00000));
    save('format', r);
    checkIntegrity(r, 'format');
    final doc = part(r, 'word/document.xml');
    for (final run in elems(doc, 'r')) {
      final rPr = child(run, 'rPr')!;
      final names = [for (final c in rPr.childElements) c.localName];
      // الترتيب حسب المخطط
      final idx = [for (final n in names) rPrOrder.indexOf(n)];
      expect(idx, orderedEquals([...idx]..sort()), reason: 'ترتيب rPr: $names');
      expect(wAttr(child(rPr, 'rFonts')!, 'cs'), 'Times New Roman');
    }
    for (final p in elems(doc, 'p')) {
      final pPr = child(p, 'pPr');
      if (pPr == null) continue;
      final idx = [for (final c in pPr.childElements) pPrOrder.indexOf(c.localName)];
      expect(idx, orderedEquals([...idx]..sort()), reason: 'ترتيب pPr');
    }
    final head = elems(doc, 'p').firstWhere((p) => paraText(p) == 'الفصل 1');
    expect(wAttr(elems(head, 'sz').first, 'val'), '36');
    final body = elems(doc, 'p').firstWhere((p) => paraText(p).startsWith('هذه فقرة'));
    expect(wAttr(elems(body, 'sz').first, 'val'), '28');
    expect(wAttr(elems(body, 'spacing').first, 'line'), '360');
    expect(wAttr(elems(body, 'jc').first, 'val'), 'both');
    expect(part(r, 'word/styles.xml').toXmlString(), contains('Times New Roman'));
  });

  test('الهوامش واتجاه الصفحة وحجم الورق', () {
    final r = docxPageSetup(sample(), margins: (1.0, 2.0, 1.5, 3.0), landscape: true, paper: Paper.a5);
    save('page', r);
    final s = elems(part(r, 'word/document.xml'), 'sectPr').last;
    final pg = child(s, 'pgSz')!, m = child(s, 'pgMar')!;
    expect((wAttr(pg, 'w'), wAttr(pg, 'h'), wAttr(pg, 'orient')), ('11906', '8391', 'landscape'));
    expect((wAttr(m, 'top'), wAttr(m, 'right'), wAttr(m, 'bottom'), wAttr(m, 'left')), ('567', '1134', '851', '1701'));
    final back = docxPageSetup(r, landscape: false);
    final pg2 = child(elems(part(back, 'word/document.xml'), 'sectPr').last, 'pgSz')!;
    expect((wAttr(pg2, 'w'), wAttr(pg2, 'h'), wAttr(pg2, 'orient')), ('8391', '11906', null));
  });

  test('الرأس والتذييل وترقيم الصفحات بحقول وورد', () {
    final r = docxHeaderFooter(sample(), const DocxHeaderFooter(header: 'وزارة التجربة', footer: 'صفحة {n} من {total}', skipFirst: true), date: DateTime(2026, 12, 30));
    save('header_footer', r);
    checkIntegrity(r, 'header_footer');
    final pkg = DocxPkg(r);
    final s = elems(pkg.document, 'sectPr').last;
    expect(elems(s, 'headerReference').length, 1);
    expect(elems(s, 'footerReference').length, 1);
    expect(child(s, 'titlePg'), isNotNull);
    final ftr = pkg.parts.keys.firstWhere((k) => k.startsWith('word/footer'));
    final x = pkg.xml(ftr)!.toXmlString();
    expect(x, contains('PAGE'));
    expect(x, contains('NUMPAGES'));
    expect(x, contains('صفحة'));
    expect(pkg.xml('[Content_Types].xml')!.toXmlString(), contains('/$ftr'));
    // تطبيق ثانٍ يستبدل ولا يكرر
    final again = docxHeaderFooter(r, const DocxHeaderFooter(footer: '{n}'));
    expect(elems(elems(DocxPkg(again).document, 'sectPr').last, 'footerReference').length, 1);
  });

  test('ضغط الصور: الصورة الكبيرة تصغر وتصير JPEG والعلاقات تتحدث', () {
    // صورة مثل الصور الحقيقية (تفاصيل عشوائية): PNG كبير، وJPEG أصغر بكثير
    final rnd = math.Random(7);
    final photo = img.Image(width: 3000, height: 2000);
    for (final p in photo) {
      final v = 90 + rnd.nextInt(80);
      p.setRgb(v, (v + p.y ~/ 10) % 256, (v + p.x ~/ 12) % 256);
    }
    final b = buildComposedDocx(WDocSpec(blocks: [const WPara('صورة كبيرة'), WImage(img.encodePng(photo))]));
    final r = docxCompressImages(b, maxSide: 1200, quality: 70);
    save('compressed', r.bytes);
    checkIntegrity(r.bytes, 'compress');
    expect(r.images, 1);
    expect(r.bytes.length, lessThan(b.length ~/ 3));
    final pkg = DocxPkg(r.bytes);
    final media = pkg.parts.keys.where((k) => k.startsWith('word/media/')).toList();
    expect(media.single.endsWith('.jpeg'), isTrue);
    final im = img.decodeJpg(pkg.parts[media.single]!)!;
    expect((im.width, im.height), (1200, 800));
    expect(pkg.xml('[Content_Types].xml')!.toXmlString(), contains('Extension="jpeg"'));
  });

  test('الدمج: النص بالترتيب، والصور والقوائم من كل ملف، ومعرّفات غير مكررة', () {
    final a = buildComposedDocx(WDocSpec(blocks: [const WHeading('الملف الأول'), WImage(png(100, 60, seed: 2)), const WList(['أ', 'ب'], numbered: true)]));
    final c = buildComposedDocx(WDocSpec(blocks: [const WHeading('الملف الثاني'), WImage(png(80, 50, seed: 3)), const WList(['ج', 'د'], numbered: true)]));
    final m = docxMerge([a, c, sample(pages: 1)]);
    save('merged', m);
    checkIntegrity(m, 'merge');
    final t = docxParaTexts(m).where((x) => x.isNotEmpty).toList();
    expect(t.indexOf('الملف الأول'), lessThan(t.indexOf('الملف الثاني')));
    expect(t, containsAll(['أ', 'د', 'الفصل 1']));
    final pkg = DocxPkg(m);
    expect(elems(pkg.document, 'drawing').length, 3);
    expect(pkg.parts.keys.where((k) => k.startsWith('word/media/')).length, 3);
    final nums = {for (final n in elems(pkg.xml('word/numbering.xml')!, 'num')) wAttr(n, 'numId')};
    for (final id in elems(pkg.document, 'numId')) {
      expect(nums.contains(wAttr(id, 'val')), isTrue, reason: 'القائمة ${wAttr(id, 'val')} معرّفة');
    }
    // abstractNum كلها قبل أول num
    final kids = [for (final e in pkg.xml('word/numbering.xml')!.rootElement.childElements) e.localName];
    expect(kids.lastIndexOf('abstractNum'), lessThan(kids.indexOf('num')));
  });

  test('الدمج مع ملفات برامج أخرى: البادئات، الرسوم البيانية بتوابعها، والإشارات المفقودة لا تتلف الناتج', () {
    // الأساس من برنامج لا يعرّف بادئة الرسم في رأس المستند، والمضاف من وورد حديث بخصائص w14
    final bare = DocxPkg(sample(pages: 1));
    final root = bare.document.rootElement;
    root.attributes.removeWhere((a) => a.name.prefix == 'xmlns' && const {'a', 'pic', 'wp', 'r'}.contains(a.name.local));
    for (final d in elems(root, 'p').where((p) => elems(p, 'drawing').isNotEmpty || p.toXmlString().contains(RegExp(r'\br:'))).toList()) {
      d.parent!.children.remove(d);
    }
    root.descendants.whereType<XmlElement>().where((e) => e.attributes.any((a) => a.name.prefix == 'r')).toList().forEach((e) => e.parent!.children.remove(e));
    final base = bare.save();
    expect(ooxmlProblems(base), isEmpty, reason: 'الأساس');

    final other = DocxPkg(buildComposedDocx(WDocSpec(blocks: [const WHeading('ملحق'), WImage(png(60, 40)), WImage(png(50, 40, seed: 5)), const WList(['س', 'ص'])])));
    final o = other.document.rootElement;
    o.setAttribute('xmlns:mc', 'http://schemas.openxmlformats.org/markup-compatibility/2006');
    o.setAttribute('xmlns:w14', 'http://schemas.microsoft.com/office/word/2010/wordml');
    o.setAttribute('mc:Ignorable', 'w14');
    elems(o, 'p').first.setAttribute('w14:paraId', '12345678');
    // رسم بياني له ملف تابع
    final eid = other.addRel('word/charts/chart1.xml', 'http://schemas.openxmlformats.org/officeDocument/2006/relationships/package', '../embeddings/b.xlsx');
    other.parts['word/charts/chart1.xml'] = Uint8List.fromList('<c:chartSpace xmlns:c="http://schemas.openxmlformats.org/drawingml/2006/chart" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><c:chart/><c:externalData r:id="$eid"/></c:chartSpace>'.codeUnits);
    other.ensureOverride('word/charts/chart1.xml', 'application/vnd.openxmlformats-officedocument.drawingml.chart+xml');
    other.parts['word/embeddings/b.xlsx'] = Uint8List.fromList([1, 2, 3]);
    other.ensureDefault('xlsx', 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet');
    final rid = other.addRel('word/document.xml', 'http://schemas.openxmlformats.org/officeDocument/2006/relationships/chart', 'charts/chart1.xml');
    final frame = elems(o, 'drawing').first.copy();
    elems(frame, 'docPr').first.setAttribute('id', '900');
    final data = elems(frame, 'graphicData').first;
    data.setAttribute('uri', 'http://schemas.openxmlformats.org/drawingml/2006/chart');
    data.children
      ..clear()
      ..add(XmlDocument.parse('<c:chart xmlns:c="http://schemas.openxmlformats.org/drawingml/2006/chart" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" r:id="$rid"/>').rootElement.copy());
    final pics = elems(o, 'drawing').toList();
    pics[0].parent!.children.add(frame);
    // الصورة الثانية مفقودة من الملف المضاف
    for (final e in elems(pics[1], 'blip')) {
      e.setAttribute('r:embed', 'rId999');
    }
    final m = docxMerge([base, other.save(), other.save()], pageBreak: false);
    save('merged_foreign', m);
    expect(ooxmlProblems(m), isEmpty);
    final pkg = DocxPkg(m);
    expect(pkg.parts.keys.where((k) => k.startsWith('word/charts/') && k.endsWith('.xml')).length, 2);
    expect(pkg.parts.keys.where((k) => k.startsWith('word/embeddings/')).length, 2);
    expect(elems(pkg.document, 'chart').length, 2);
    expect(elems(pkg.document, 'blip').length, 2, reason: 'الصورة المفقودة وحدها تُحذف');
    expect(pkg.document.rootElement.getAttribute('mc:Ignorable'), contains('w14'), reason: 'وإلا رفض وورد الملف');
  });

  test('الصفحات: العدّ، الاستخراج بالترتيب، والتقسيم', () {
    final b = sample();
    expect(docxPageCount(b, PageMode.manual), 3);
    final picked = docxPickPages(b, [2, 0], PageMode.manual);
    save('pages_3_1', picked);
    checkIntegrity(picked, 'pick');
    final t = docxParaTexts(picked).where((x) => x.trim().isNotEmpty).toList();
    expect(t.first, 'الفصل 3');
    expect(t, contains('الفصل 1'));
    expect(t, isNot(contains('الفصل 2')));
    final parts = docxSplit(b, PageMode.manual);
    expect(parts.length, 3);
    for (var i = 0; i < 3; i++) {
      checkIntegrity(parts[i], 'split $i');
      final pt = docxParaTexts(parts[i]);
      expect(pt, contains('الفصل ${i + 1}'));
      expect(pt.where((x) => x.startsWith('الفصل')).length, 1);
    }
    // الصورة في الصفحة الأخيرة فقط
    expect(DocxPkg(parts[0]).parts.keys.where((k) => k.startsWith('word/media/')), isEmpty, reason: 'الصور غير المستعملة تُحذف');
    expect(DocxPkg(parts[2]).parts.keys.where((k) => k.startsWith('word/media/')).length, 1);
    expect(docxSplit(b, PageMode.manual, every: 2).length, 2);
    expect(docxPageCount(b, PageMode.headings), 3);
  });

  test('صفحات وورد المحفوظة: فقرة تمتد على صفحتين تنقسم عند العلامة', () {
    final b = runs('<w:p><w:r><w:rPr><w:b/></w:rPr><w:t>أول الصفحة الأولى</w:t></w:r></w:p>'
        '<w:p><w:r><w:t xml:space="preserve">نهاية الأولى </w:t><w:lastRenderedPageBreak/><w:t>بداية الثانية</w:t></w:r><w:r><w:t xml:space="preserve"> وتكملتها</w:t></w:r></w:p>'
        '<w:p><w:r><w:lastRenderedPageBreak/><w:t>الصفحة الثالثة</w:t></w:r></w:p>'
        '<w:p/>');
    expect(docxHasRenderedPages(b), isTrue);
    expect(docxPageCount(b, PageMode.rendered), 3);
    expect(docxPageCount(b, PageMode.manual), 1);
    final second = docxPickPages(b, [1], PageMode.rendered);
    checkIntegrity(second, 'rendered');
    expect(docxParaTexts(second).where((x) => x.isNotEmpty).toList(), ['بداية الثانية وتكملتها']);
    final first = docxParaTexts(docxPickPages(b, [0], PageMode.rendered)).where((x) => x.isNotEmpty).toList();
    expect(first, ['أول الصفحة الأولى', 'نهاية الأولى ']);
  });

  test('تعديل الفقرات بأقل تغيير: الكلمات الأخرى تبقى بتنسيقها', () {
    final b = runs('<w:p><w:r><w:rPr><w:b/></w:rPr><w:t xml:space="preserve">السيد </w:t></w:r><w:r><w:t>المدير المحترم</w:t></w:r></w:p>');
    final r = docxReplaceParas(b, {0: 'السيد المدير العام المحترم'});
    expect(docxParaTexts(r).first, 'السيد المدير العام المحترم');
    final rs = elems(part(r, 'word/document.xml'), 'r').toList();
    expect(rs.first.innerText, 'السيد ');
    expect(elems(rs.first, 'b').length, 1);
  });

  test('المقارنة: مضافة ومحذوفة ومعدّلة والكلمات المتغيرة', () {
    final a = ['المقدمة', 'الفقرة الأولى عن الجرد السنوي', 'فقرة ستحذف', 'الخاتمة'];
    final b = ['المقدمة', 'الفقرة الأولى عن الجرد الشهري', 'الخاتمة', 'فقرة جديدة مضافة'];
    final r = compareParagraphs(a, b);
    expect(r.count(DiffKind.same), 2);
    expect(r.count(DiffKind.changed), 1);
    expect(r.count(DiffKind.removed), 1);
    expect(r.count(DiffKind.added), 1);
    final ch = r.diffs.firstWhere((d) => d.kind == DiffKind.changed);
    expect(ch.words.where((w) => w.kind == DiffKind.removed).single.text, 'السنوي');
    expect(ch.words.where((w) => w.kind == DiffKind.added).single.text, 'الشهري');
    expect(compareParagraphs(a, a).identical, isTrue);
    final rep = compareReportDocx(r, 'أ', 'ب');
    save('compare_report', rep);
    expect(docxParaTexts(rep).join('\n'), contains('الشهري'));
  });

  test('التدقيق: قراءة جواب الذكاء ورفض ما ليس تصحيحاً', () {
    final paras = ['هذة جملة فيها خطا', 'سليمة', 'فقرة طويلة لا يجوز أن تُختصر إلى كلمة'];
    final fixes = parseProofreading(
        '```json\n{"fixes":[{"i":0,"text":"هذه جملة فيها خطأ"},{"i":1,"text":"سليمة"},{"i":2,"text":"كلمة"},{"i":9,"text":"x"}]}\n```', paras, {0, 1, 2});
    expect(fixes.length, 1);
    expect(fixes.single.after, 'هذه جملة فيها خطأ');
    expect(parseProofreading('ليس JSON', paras, {0}), isEmpty);
    final batches = proofBatches(List.generate(150, (i) => 'فقرة رقم $i'), maxParas: 60);
    expect(batches.length, 3);
    expect(batches.expand((x) => x).length, 150);
  });
}
