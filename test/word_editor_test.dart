import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:nexa/core/word/docx_model.dart';
import 'package:nexa/core/word/docx_pkg.dart';
import 'package:nexa/core/word/word_compose.dart';
import 'package:nexa/core/word/word_tools.dart';

/// محرر وورد: القراءة والحفظ بدون تغيير يبقي كل شيء، والتنسيق والجداول ومربع النص والرسم وحدود الصفحة والقوائم والأنماط والبحث.
/// النواتج في build/test_out/word_editor وتُفحص بـ python-docx وليبر أوفيس (expected.json).
void main() {
  final out = Directory('build/test_out/word_editor')..createSync(recursive: true);
  final expected = <String, Object>{};
  void save(String name, Uint8List b, Map<String, Object> e) {
    File('${out.path}/$name.docx').writeAsBytesSync(b);
    expected['$name.docx'] = e;
  }

  tearDownAll(() => File('${out.path}/expected.json').writeAsStringSync(const JsonEncoder.withIndent(' ').convert(expected)));

  Uint8List png(int w, int h) {
    final im = img.Image(width: w, height: h);
    for (final p in im) {
      p.setRgb((p.x * 7) % 256, (p.y * 5) % 256, 90);
    }
    return img.encodePng(im);
  }

  Uint8List sample() => buildComposedDocx(WDocSpec(blocks: [
        const WHeading('تقرير المخازن'),
        const WPara('هذه فقرة تجريبية عن جرد المخازن.'),
        const WList(['البند الأول', 'البند الثاني']),
        const WTable([
          ['الاسم', 'الرقم'],
          ['أحمد', '15'],
        ]),
        WImage(png(200, 120)),
        const WBox('ملاحظة مهمة'),
      ]));

  test('الحفظ بدون تغيير: نفس النصوص والصور والجداول', () {
    final src = sample();
    final d = WordDoc.parse(src);
    expect(d.blocks.whereType<ETable>().length, 1);
    final b = d.save();
    save('unchanged', b, {'paras': docxParaTexts(src).where((t) => t.trim().isNotEmpty).toList(), 'tables': 1, 'images': 1});
    expect(docxParaTexts(b), docxParaTexts(src));
    expect(DocxPkg(b).parts.keys.where((k) => k.startsWith('word/media/')).length, 1);
    // الصورة وحدها في فقرتها: عنصر صورة يُغيَّر حجمه، ويبقى كما في الملف بلا تعديل
    final im = d.blocks.whereType<EImage>().single;
    expect((im.orig != null, im.dirty), (true, false));
  });

  test('تنسيق جزء من الفقرة: عريض ولون وتظليل وخط وحجم، والباقي كما هو', () {
    final d = WordDoc.parse(sample());
    final p = d.blocks.whereType<EPara>().firstWhere((x) => x.text.startsWith('هذه فقرة'));
    final i = p.text.indexOf('جرد');
    styleRange(p, i, i + 3, (s) => s.copyWith(bold: true, color: 'C00000', highlight: 'FFFF00', font: 'Simplified Arabic', size: 16));
    expect(p.segs.length, 3);
    expect(p.segs[1].text, 'جرد');
    expect(p.segs[1].style.bold, isTrue);
    expect(p.segs[0].style.bold, isFalse);
    final b = d.save();
    final again = WordDoc.parse(b).blocks.whereType<EPara>().firstWhere((x) => x.text.startsWith('هذه فقرة'));
    final seg = again.segs.firstWhere((s) => s.text == 'جرد');
    expect((seg.style.bold, seg.style.color, seg.style.highlight, seg.style.font, seg.style.size), (true, 'C00000', 'FFFF00', 'Simplified Arabic', 16.0));
    expect(again.text, p.text);
    save('styled', b, {
      'runs': [
        {'text': 'جرد', 'bold': true, 'color': 'C00000', 'fill': 'FFFF00', 'font': 'Simplified Arabic', 'size': 16},
      ],
    });
  });

  test('الكتابة والقسمة والدمج: الكتابة الجديدة تأخذ تنسيق مكانها أو تنسيق الكتابة المختار', () {
    final p = EPara([RSeg('مرحبا ', const RStyle()), RSeg('بالعالم', const RStyle(bold: true))], const PStyle());
    applyTextChange(p, p.text, 'مرحبا بالعالم الجميل');
    expect(p.segs.last.text, 'بالعالم الجميل');
    expect(p.segs.last.style.bold, isTrue);
    applyTextChange(p, p.text, 'أهلاً مرحبا بالعالم الجميل', typing: const RStyle(italic: true));
    expect(p.segs.first.text, 'أهلاً ');
    expect(p.segs.first.style.italic, isTrue);
    applyTextChange(p, p.text, 'أهلاً بالعالم الجميل');
    expect(p.text, 'أهلاً بالعالم الجميل');
    final (a, b) = splitPara(p, 6);
    expect((a.text, b.text), ('أهلاً ', 'بالعالم الجميل'));
    expect(joinParas(a, b).text, p.text);
    // حذف كائن من وسط الفقرة يحذفه
    final o = EPara([RSeg('أ', const RStyle()), RSeg(objChar, const RStyle(), obj: WordDoc.parseEl('<w:r><w:tab/></w:r>')), RSeg('ب', const RStyle())], const PStyle());
    applyTextChange(o, o.text, 'أب');
    expect(o.segs.any((s) => s.obj != null), isFalse);
  });

  test('الفقرة: المحاذاة والمسافات والتعداد والترقيم والأنماط', () {
    final d = WordDoc.parse(sample());
    final p = d.blocks.whereType<EPara>().firstWhere((x) => x.text.startsWith('هذه فقرة'));
    p
      ..p = p.p.copyWith(align: PAlign.center, indStart: 567, firstLine: 283, before: 6, after: 12, line: 1.5, list: PList.number)
      ..dirty = true;
    final h = d.blocks.whereType<EPara>().first;
    h
      ..p = h.p.copyWith(styleId: 'Heading2')
      ..dirty = true;
    final bul = EPara.empty(p: const PStyle(list: PList.bullet, rtl: true));
    applyTextChange(bul, '', 'نقطة جديدة');
    d.blocks.insert(2, bul);
    final b = d.save();
    final pkg = DocxPkg(b);
    expect(pkg.has('word/numbering.xml'), isTrue);
    final num = pkg.xml('word/numbering.xml')!.toXmlString();
    expect(num, contains('w:numId="${PList.bullet.numId}"'));
    expect(num, contains('w:numId="${PList.number.numId}"'));
    expect(pkg.xml('word/styles.xml')!.toXmlString(), contains('w:styleId="Heading2"'));
    final again = WordDoc.parse(b);
    final p2 = again.blocks.whereType<EPara>().firstWhere((x) => x.text.startsWith('هذه فقرة'));
    expect((p2.p.align, p2.p.indStart, p2.p.firstLine, p2.p.before, p2.p.after, p2.p.line, p2.p.list), (PAlign.center, 567, 283, 6.0, 12.0, 1.5, PList.number));
    expect(again.blocks.whereType<EPara>().firstWhere((x) => x.text == 'نقطة جديدة').p.list, PList.bullet);
    expect(again.blocks.whereType<EPara>().first.p.styleId, 'Heading2');
    save('paragraphs', b, {'styles': ['Heading2'], 'numbering': true, 'texts': ['نقطة جديدة', 'هذه فقرة تجريبية عن جرد المخازن.']});
  });

  test('الجداول: إدراج جدول جديد، تظليل، وإضافة صف وعمود لجدول موجود', () {
    final d = WordDoc.parse(sample());
    final t = d.blocks.whereType<ETable>().first;
    t.rows.add([ECell([EPara.empty()]), ECell([EPara.empty()])]);
    applyTextChange(t.rows[2][0].paras.first, '', 'سارة');
    applyTextChange(t.rows[2][1].paras.first, '', '22');
    for (final r in t.rows) {
      r.add(ECell([EPara.empty()]));
    }
    t.rows[0][2].shade = 'FFC000';
    t
      ..structural = true
      ..dirty = true;
    final nt = ETable([
      for (var r = 0; r < 3; r++) [for (var c = 0; c < 4; c++) ECell([EPara([RSeg('خ$r$c', const RStyle())], const PStyle(rtl: true))..dirty = true], shade: r == 0 ? 'D9E2F3' : null)],
    ])
      ..dirty = true;
    d.blocks.add(nt);
    final b = d.save();
    final again = WordDoc.parse(b).blocks.whereType<ETable>().toList();
    expect(again.length, 2);
    expect((again[0].rows.length, again[0].cols), (3, 3));
    expect(again[0].rows[2][0].paras.first.text, 'سارة');
    expect(again[0].rows[0][2].shade, 'FFC000');
    expect((again[1].rows.length, again[1].cols), (3, 4));
    expect(again[1].rows[0][0].shade, 'D9E2F3');
    save('tables', b, {
      'tables': [
        [3, 3],
        [3, 4],
      ],
      'cell': ['سارة', 'خ23'],
      'shade': 'FFC000',
    });
  });

  test('مربع نص ورسم وصورة وصفحة جديدة وحدود الصفحة', () {
    final d = WordDoc.parse(sample());
    // مربع النص الموجود في الملف يُقرأ كمربع نص قابل للتحرير؟ (WBox جدول بخلية في الإنشاء) — نضيف واحداً جديداً
    final box = ETextBox(EPara([RSeg('داخل المربع', const RStyle(bold: true))], const PStyle(rtl: true, align: PAlign.center)), widthCm: 7, heightCm: 2, border: 'C00000', fill: 'FFF4CC')..dirty = true;
    d.blocks.add(box);
    d.blocks.add(EImage(png(120, 60), widthCm: 5));
    d.blocks.add(EPara([RSeg(objChar, const RStyle(), obj: WordDoc.parseEl('<w:r><w:br w:type="page"/></w:r>'))], const PStyle())..dirty = true);
    d.blocks.add(EPara([RSeg('الصفحة الأخيرة', const RStyle())], const PStyle(rtl: true))..dirty = true);
    d.pageBorder = const PageBorder(style: 'double', widthPt: 1.5, color: '1F3864');
    d.pageBorderChanged = true;
    final b = d.save();
    final pkg = DocxPkg(b);
    final xml = pkg.document.toXmlString();
    expect(xml, contains('wps:txbx'));
    expect(xml, contains('w:pgBorders'));
    expect(xml, contains('w:val="double"'));
    expect(pkg.parts.keys.where((k) => k.startsWith('word/media/')).length, 2);
    final again = WordDoc.parse(b);
    final tb = again.blocks.whereType<ETextBox>().single;
    expect((tb.para.text, tb.border, tb.fill), ('داخل المربع', 'C00000', 'FFF4CC'));
    expect(again.pageBorder?.style, 'double');
    expect(again.pageBorder?.color, '1F3864');
    // حفظ ثانٍ من نفس النموذج بلا تغيير يعطي نفس المحتوى
    expect(docxParaTexts(again.save()), docxParaTexts(b));
    save('objects', b, {'texts': ['داخل المربع', 'الصفحة الأخيرة'], 'images': 2, 'pageBorder': 'double', 'minPages': 2});
  });

  test('البحث والاستبدال في الفقرات والجداول مع بقاء التنسيق', () {
    final d = WordDoc.parse(sample());
    final hits = findInDoc(d.blocks, 'البند');
    expect(hits.length, 2);
    expect(findInDoc(d.blocks, 'أحمد').single.$2, greaterThanOrEqualTo(0), reason: 'داخل الجدول');
    final p = d.blocks.whereType<EPara>().firstWhere((x) => x.text.startsWith('هذه فقرة'));
    styleRange(p, 0, 3, (s) => s.copyWith(bold: true));
    final n = replaceAllInDoc(d.blocks, 'المخازن', 'المستودعات');
    expect(n, 2);
    expect(replaceAllInDoc(d.blocks, 'أحمد', 'أحمد علي'), 1);
    expect(p.segs.first.style.bold, isTrue);
    final b = d.save();
    final texts = docxParaTexts(b);
    expect(texts, contains('هذه فقرة تجريبية عن جرد المستودعات.'));
    expect(texts, contains('أحمد علي'));
    expect(texts.where((t) => t.contains('المخازن')), isEmpty);
    save('replaced', b, {'texts': ['هذه فقرة تجريبية عن جرد المستودعات.', 'أحمد علي']});
  });
}
