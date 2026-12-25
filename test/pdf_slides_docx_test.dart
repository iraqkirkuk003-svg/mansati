import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/convert/pdf_to_docx.dart';
import 'package:nexa/core/edit/docx_edit.dart';
import 'package:nexa/core/ooxml/docx_parser.dart';
import 'package:nexa/core/pdf/pdf_edit.dart' show LayoutCharData, dropInnerZeroWidth;
import 'package:nexa/core/pdf/pdf_layout.dart';
import 'package:pdfrx/pdfrx.dart';

/// PDF شرائح عرض (عريض 960×540، صور جنب بعض وكلام جنب الصور) ← وورد:
/// نفس عدد الصفحات (ما تنكسر الشريحة لصفحتين)، كل صورة وكل كلام بمكانه، والكلام ينعدل.
/// الملف وهمي (انعمل بـ python-pptx + LibreOffice)، مو من ملفات عباس.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final tmp = Directory.systemTemp.createTempSync('slides_tmp');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (call) async => tmp.path);
  setUpAll(() async => pdfrxInitialize());
  final out = Directory('build/test_out/pdf_layout')..createSync(recursive: true);

  test('شرائح PDF ← وورد: ٣ صفحات بالضبط، الصور والكلام بمكانهم، والنص ينقرا وينعدل', () async {
    final bytes = (await pdfToRichDocx('test/fixtures/slides_landscape.pdf'))!;
    File('${out.path}/slides.docx').writeAsBytesSync(bytes);
    final z = ZipDecoder().decodeBytes(bytes);
    final xml = utf8.decode(z.findFile('word/document.xml')!.content as List<int>);

    // صفحة الوورد بقياس الشريحة، وكل شريحة صفحة وحدة
    expect(xml, contains('<w:pgSz w:w="19200" w:h="10800"/>'));
    expect('<w:pageBreakBefore/>'.allMatches(xml).length, 2);
    expect(xml.contains('w:type="page"'), isFalse, reason: 'ماكو كسر صفحة زايد');

    // كل الصور (٥) بالوورد وبمكانها داخل الصفحة
    expect(z.files.where((f) => f.name.startsWith('word/media/')).length, 5);
    final anchors = RegExp(r'<wp:positionH relativeFrom="page"><wp:posOffset>(-?\d+)</wp:posOffset></wp:positionH>'
            r'<wp:positionV relativeFrom="page"><wp:posOffset>(-?\d+)</wp:posOffset></wp:positionV><wp:extent cx="(\d+)" cy="(\d+)"/>')
        .allMatches(xml)
        .toList();
    expect(anchors.length, greaterThanOrEqualTo(5 + 6));
    for (final a in anchors) {
      final x = int.parse(a[1]!) / 12700, y = int.parse(a[2]!) / 12700, w = int.parse(a[3]!) / 12700, h = int.parse(a[4]!) / 12700;
      expect(x, greaterThanOrEqualTo(-0.5));
      expect(y, greaterThanOrEqualTo(-0.5));
      expect(x + w, lessThanOrEqualTo(960.5), reason: 'ما تطلع برة الصفحة');
      expect(y + h, lessThanOrEqualTo(540.5));
    }
    // الصور الثلاث بالشريحة الأولى جنب بعض (نفس الارتفاع، يمين بعض)
    final pics = RegExp(r'behindDoc="1".*?<wp:posOffset>(\d+)</wp:posOffset>.*?<wp:posOffset>(\d+)</wp:posOffset>')
        .allMatches(xml)
        .map((m) => (int.parse(m[1]!) / 12700, int.parse(m[2]!) / 12700))
        .toList();
    expect(pics.length, 5);
    final first3 = pics.take(3).toList()..sort((a, b) => a.$1.compareTo(b.$1));
    expect(first3.map((p) => p.$2).every((y) => (y - first3.first.$2).abs() < 4), isTrue, reason: 'نفس الارتفاع');
    expect(first3[1].$1 - first3[0].$1, closeTo(290, 6));

    // مربع الكلام تحت الصورة بنفس مكانه (y≈380)
    final cap = RegExp(r'<wp:positionV relativeFrom="page"><wp:posOffset>(\d+)</wp:posOffset></wp:positionV>(?:(?!</wp:anchor>).)*Caption under the picture')
        .firstMatch(xml)!;
    expect(int.parse(cap[1]!) / 12700, closeTo(383, 12));
    // العنوان (سطر واحد بالأصل) ما ينكسر، والفقرة الطويلة (سطرين) تلتف بمربعها
    final title = RegExp(r'<wps:bodyPr[^>]*wrap="(\w+)"(?:(?!</wp:anchor>).)*?</wps:wsp>').allMatches(xml).toList();
    expect(title.isNotEmpty, isTrue);
    final head = RegExp(r'wrap="none"(?:(?!<wp:anchor ).)*?Synthetic Slide One|Synthetic Slide One(?:(?!</wp:anchor>).)*?wrap="none"').hasMatch(xml);
    expect(head, isTrue, reason: 'العنوان سطر واحد');
    expect(RegExp(r'Left column text that wraps(?:(?!</wp:anchor>).)*?wrap="square"', caseSensitive: false).hasMatch(xml) ||
        RegExp(r'First point about(?:(?!</wp:anchor>).)*?wrap="square"').hasMatch(xml), isTrue);

    // قارئ نيكسا يقرا الكلام الي بالمربعات (مو فارغ)
    final text = parseDocx(bytes).plainText;
    for (final s in ['Synthetic Slide One', 'Left Column Heading', 'Caption under the picture', 'عنوان تجريبي للشريحة']) {
      expect(text, contains(s));
    }
    expect(text, contains('Three pictures sit next to each other'));

    // محرر الوورد: كل مربع فقرة لحاله، والفقرة الحاوية ما بيها كلام؛ التعديل يبقي الصور
    final paras = docxParagraphs(bytes);
    final ci = paras.indexWhere((p) => p.text == 'Caption under the picture');
    expect(ci, greaterThanOrEqualTo(0));
    expect(paras.where((p) => p.text.contains('Synthetic Slide One') && p.text.contains('Three pictures')), isEmpty);
    final edited = setDocxParagraphs(bytes, {paras[ci].index: 'Caption changed'});
    final ex = utf8.decode(ZipDecoder().decodeBytes(edited).findFile('word/document.xml')!.content as List<int>);
    expect(ex, contains('Caption changed'));
    expect(ex.contains('Caption under the picture'), isFalse);
    expect('<wp:anchor '.allMatches(ex).length, '<wp:anchor '.allMatches(xml).length, reason: 'الصور والمربعات كلها باقية');
  });

  test('حروف LibreOffice العربية: الفراغ بلا عرض جوه الحرف ينشال، والحرفين المتبدلين ما يكسرون السطر', () {
    // نفس أرقام pdfium لعنوان «عنوان تجريبي للشريحة» (30 نقطة) بالملف الوهمي
    LayoutCharData ch(int code, double l, double r, double t, double b) =>
        (code: code, l: l, t: t, r: r, b: b, size: 30, bold: true, color: 0xFF960000);
    final cs = <LayoutCharData>[
      ch(0x639, 735.6, 751.9, 62.3, 80), ch(0x646, 725.6, 736.9, 58, 80), ch(0x648, 717.3, 728.5, 65.4, 85), ch(0x627, 712.5, 715.7, 52.6, 80),
      ch(0x646, 692.4, 708.2, 58.3, 80), ch(0x20, 690.8, 690.8, 73.5, 73.5), // فراغ حقيقي بين كلمتين (بالفجوة)
      ch(0x62a, 672.2, 681.9, 55.8, 80), ch(0x62c, 654.9, 673.3, 62.1, 85), ch(0x631, 642.5, 655.8, 66.2, 80.9),
      ch(0x20, 629.8, 629.8, 73.8, 73.8), // فراغ بلا عرض جوه «ب»
      ch(0x64a, 603.2, 623.1, 67.5, 80.5), ch(0x628, 622.0, 633.3, 62.7, 79.5), ch(0x64a, 633.2, 641.3, 76.8, 81.3), // الياءين متبدلين
      ch(0x20, 593.2, 601.5, 73.5, 73.5),
      ch(0x644, 585.5, 592.8, 52.9, 80), ch(0x644, 576.7, 586.2, 52.9, 80), ch(0x634, 559.0, 577.8, 58.8, 80), ch(0x631, 546.7, 560.1, 66.2, 80.9),
      ch(0x20, 534.0, 534.0, 73.8, 73.8), // فراغ بلا عرض جوه «ح»
      ch(0x64a, 537.4, 545.6, 76.8, 81.3), ch(0x62d, 519.0, 537.5, 62.1, 73.5), ch(0x629, 508.7, 520.0, 55.3, 80),
    ];
    final kept = dropInnerZeroWidth(cs);
    expect(cs.length - kept.length, 2, reason: 'بس الفراغين الي جوه الحروف');
    expect(kept.where((c) => c.code == 0x20 && c.l == 690.8), isNotEmpty, reason: 'الفراغ بين الكلمتين يبقى');
    final lines = buildLines(kept);
    expect(lines.length, 1, reason: 'سطر واحد مو اثنين');
    expect(lines.single.text, 'عنوان تجريبي للشريحة');
  });
}
