import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:mansati/core/edit/docx_edit.dart';
import 'package:mansati/core/edit/inpaint.dart';
import 'package:mansati/core/ooxml/docx_parser.dart';

void main() {
  final out = Directory('build/test_out')..createSync(recursive: true);

  test('محرر الوورد: تغيير فقرة مع بقاء التنسيق، وخلية جدول', () {
    final b = File('test/fixtures/sample.docx').readAsBytesSync();
    final ps = docxParagraphs(b);
    final name = ps.firstWhere((p) => p.text.startsWith('الاسم'));
    final cell = ps.firstWhere((p) => p.text == '123456');
    expect(cell.inTable, isTrue);
    final edited = setDocxParagraphs(b, {name.index: 'الاسم: عبد الأمير كاظم', cell.index: '654321'});
    File('${out.path}/edited.docx').writeAsBytesSync(edited);
    final d = parseDocx(edited);
    final p = d.blocks.whereType<DocParagraph>().firstWhere((p) => p.plainText.startsWith('الاسم'));
    expect(p.plainText, 'الاسم: عبد الأمير كاظم');
    expect(p.runs.first.bold, isTrue); // تنسيق أول كلمة
    expect(d.plainText, contains('654321'));
    expect(d.plainText.contains('123456'), isFalse);
    expect(docxParagraphs(edited).length, ps.length);
  });

  test('مسح الكتابة من الصورة: الخلفية ترجع مكانها', () {
    final im = img.Image(width: 120, height: 80);
    img.fill(im, color: img.ColorRgb8(220, 200, 180));
    img.fillRect(im, x1: 40, y1: 30, x2: 80, y2: 45, color: img.ColorRgb8(10, 10, 10)); // "كتابة"
    final mask = maskFromStrokes(120, 80, [
      [(0.30, 0.47), (0.70, 0.47)],
    ], 0.2);
    final res = inpaint(im, mask);
    final p = res.getPixel(60, 37);
    expect((p.r - 220).abs(), lessThan(6));
    expect((p.g - 200).abs(), lessThan(6));
    expect((p.b - 180).abs(), lessThan(6));
    // خارج القناع ما يتغير
    expect(res.getPixel(5, 5).r, 220);
  });
}
