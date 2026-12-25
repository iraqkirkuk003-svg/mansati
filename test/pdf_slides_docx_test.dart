import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/convert/pdf_to_docx.dart';
import 'package:nexa/core/edit/docx_edit.dart';
import 'package:nexa/core/ooxml/docx_parser.dart';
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
}
