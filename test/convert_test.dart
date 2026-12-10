import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:mansati/core/convert/pdf_builder.dart';
import 'package:mansati/core/ooxml/docx_parser.dart';
import 'package:mansati/core/ooxml/pptx_parser.dart';
import 'package:mansati/core/ooxml/xlsx_parser.dart';
import 'package:mansati/core/csv_parser.dart';
import 'package:mansati/core/tables/xlsx_builder.dart';
import 'package:mansati/core/text_decode.dart';

Uint8List fx(String name) => File('test/fixtures/$name').readAsBytesSync();

void main() {
  final out = Directory('build/test_out')..createSync(recursive: true);
  late PdfFonts fonts;

  setUpAll(() {
    ByteData bd(String p) => ByteData.sublistView(File(p).readAsBytesSync());
    fonts = PdfFonts(bd('assets/fonts/NotoNaskhArabic-Regular.ttf'), bd('assets/fonts/NotoNaskhArabic-Bold.ttf'));
  });

  void save(String name, Uint8List pdf) {
    expect(String.fromCharCodes(pdf.sublist(0, 4)), '%PDF');
    File('${out.path}/$name').writeAsBytesSync(pdf);
  }

  test('وورد -> PDF (نص عربي، جداول بعرضها واتجاهها)', () async {
    save('word.pdf', await docxToPdf(parseDocx(fx('sample.docx')), fonts));
    save('word_rtl_table.pdf', await docxToPdf(parseDocx(fx('table_rtl.docx')), fonts));
    save('word_target.pdf', await docxToPdf(parseDocx(fx('target.docx')), fonts));
  });

  test('إكسل -> PDF (كل الأوراق)', () async {
    final wb = parseXlsx(fx('ref.xlsx'));
    save('excel.pdf', await tablesToPdf([for (final s in wb.sheets) (s.name, s.rows)], fonts));
  });

  test('بوربوينت ونص -> PDF', () async {
    save('slides.pdf', await pptxToPdf(parsePptx(fx('sample.pptx')), fonts));
    save('text.pdf', await textToPdf('سطر عربي\nEnglish line\n\n١٢٣ و 456', fonts));
  });

  test('صور -> PDF', () async {
    final a = img.Image(width: 300, height: 200)..clear(img.ColorRgb8(200, 30, 30));
    final b = img.Image(width: 200, height: 300)..clear(img.ColorRgb8(30, 30, 200));
    final pdf = await imagesToPdf([img.encodePng(a), img.encodeJpg(b)]);
    save('images.pdf', pdf);
    save('images_original.pdf', await imagesToPdf([img.encodePng(a)], fit: ImageFit.original));
  });

  test('CSV -> إكسل: الأرقام الطويلة والأصفار بالبداية تبقى صح', () {
    final rows = parseCsv(decodeText(fx('target.csv')))
      ..add(['007', '199012345678', '12.5']);
    final x = buildXlsx([('بيانات', rows), ('بيانات', [['a']])]);
    File('${out.path}/from_csv.xlsx').writeAsBytesSync(x);
    final wb = parseXlsx(x);
    expect(wb.sheets.length, 2);
    expect(wb.sheets[0].rows[1][0], 'عبد الأمير كاظم');
    expect(wb.sheets[0].rows.last, ['007', '199012345678', '12.5']);
    expect(wb.sheets[1].name, 'بيانات 2');
  });
}
