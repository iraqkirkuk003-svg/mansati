import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mansati/core/csv_parser.dart';
import 'package:mansati/core/file_kind.dart';
import 'package:mansati/core/ooxml/docx_parser.dart';
import 'package:mansati/core/ooxml/pptx_parser.dart';
import 'package:mansati/core/ooxml/xlsx_parser.dart';
import 'package:mansati/core/ole/xls_parser.dart';
import 'package:mansati/core/ooxml/spreadsheet.dart';
import 'package:mansati/core/text_decode.dart';

Uint8List fx(String name) => File('test/fixtures/$name').readAsBytesSync();

void main() {
  group('إكسل', () {
    test('نصوص مشتركة، أرقام طويلة، تواريخ، نسب، منطقي، دمج، ورقة مخفية', () {
      final wb = parseXlsx(fx('shared.xlsx'));
      expect(wb.sheets.map((s) => s.name), ['الرواتب', 'مخفية']);
      final s = wb.sheets[0];
      expect(s.hidden, isFalse);
      expect(wb.sheets[1].hidden, isTrue);
      expect(s.rows.length, 4);
      expect(s.maxCols, 27); // لحد العمود AA
      expect(s.rows[0].take(3).toList(), ['الاسم', 'الرقم الإحصائي', ' نقيب ']);
      final r = s.rows[1];
      expect(r[0], 'حمزة عطية'); // نص منسق + بدون النطق الصوتي
      expect(r[1], '199012345678'); // بدون صيغة أُسية
      expect(r[2], '2024-03-15');
      expect(r[3], '25%');
      expect(r[4], '2023-12-01 12:00');
      expect(r[5], '1250000.5');
      expect(r[6], 'TRUE');
      expect(r[7], 'حمزة عطية');
      expect(s.rows[2].every((c) => c.isEmpty), isTrue); // صف فارغ محفوظ بمكانه
      expect(s.rows[3][2], '0.1');
      expect(s.rows[3][26], 'بعيد');
      expect(s.merged, ['A1:A2']);
      expect(wb.sheets[1].rows[0][0], '3.14159');
    });

    test('ملف من openpyxl (نصوص مباشرة + تنسيق تاريخ مخصص)', () {
      final wb = parseXlsx(fx('sample.xlsx'));
      expect(wb.sheets.map((s) => s.name), ['الأسماء', 'عجلات']);
      final s = wb.sheets[0];
      expect(s.rows[0], ['الاسم', 'الرقم', 'التاريخ', 'نسبة']);
      expect(s.rows[1], ['حمزة', '1001', '2024-03-15', '0.5']);
      expect(s.rows[2], ['عبد الأمير', '1002', '2023-12-01', '1.25']);
      expect(s.rows[4][0], 'بعد فراغ');
      final s2 = wb.sheets[1];
      expect(s2.rows[1][1], 'JTMHV05J');
      expect(s2.rows[2][2], 'TRUE');
    });

    test('أسماء الأعمدة والتنسيقات', () {
      expect(colName(0), 'A');
      expect(colName(25), 'Z');
      expect(colName(26), 'AA');
      expect(colIndexOfRef('AB12'), 27);
      expect(isDateFormatCode('dd/mm/yyyy'), isTrue);
      expect(isDateFormatCode('h:mm AM/PM'), isTrue);
      expect(isDateFormatCode('#,##0.00 "د.ع"'), isFalse);
      expect(isDateFormatCode('0.00%'), isFalse);
      expect(isDateFormatCode('[Red]#,##0'), isFalse);
      expect(isDateFormatCode('[h]:mm'), isFalse);
      expect(formatNumber(1.0), '1');
      expect(formatNumber(0.1 + 0.2), '0.3');
      expect(formatExcelDate(45366), '2024-03-15');
    });
  });

  group('إكسل قديم xls', () {
    test('نصوص عربية، أرقام طويلة، تواريخ، منطقي، أرقام RK، ورقة كبيرة بنصوص متقطعة', () {
      final wb = parseXls(fx('legacy.xls'));
      expect(wb.sheets.map((s) => s.name), ['الموقف', 'كبير']);
      final s = wb.sheets[0];
      expect(s.rows[0], ['ت', 'الاسم الثلاثي', 'الرقم الإحصائي', 'الرتبة', 'تاريخ التعيين', 'الراتب', 'فعال']);
      expect(s.rows[1], ['1', 'حمزه عطيه جاسم', '199012345678', 'نقيب', '2015-03-01', '1250000.5', 'TRUE']);
      expect(s.rows[2][6], 'FALSE');
      expect(s.rows[3][4], '2020-06-30');
      expect(s.rows[4].every((c) => c.isEmpty), isTrue);
      expect(s.rows[5].sublist(0, 4), ['سطر بعد فراغ', '', '123', '-7.25']);
      final big = wb.sheets[1];
      expect(big.rows.length, 1501);
      expect(big.rows[999][0], 'اسم رقم 999 عبد الأمير حسين كاظم');
      expect(big.rows[999][1], '1498.5');
      expect(big.rows[1500][0], 'English and عربي mixed');
      for (var i = 0; i < 1500; i++) {
        expect(big.rows[i][0], 'اسم رقم $i عبد الأمير حسين كاظم');
      }
    });
    test('يتعرف عليه من المحتوى ومن الامتداد', () {
      expect(detectKind('a.xls', fx('legacy.xls')), FileKind.excel);
      expect(detectKind('بدون', fx('legacy.xls')), FileKind.excel);
      expect(parseSpreadsheet(fx('legacy.xls')).sheets.length, 2);
      expect(parseSpreadsheet(fx('ref.xlsx')).sheets.length, 1);
    });
  });

  group('وورد', () {
    test('عناوين، تنسيق، جداول', () {
      final d = parseDocx(fx('sample.docx'));
      final paras = d.blocks.whereType<DocParagraph>().toList();
      final h = paras.firstWhere((p) => p.plainText == 'كتاب رسمي');
      expect(h.headingLevel, 1);
      final name = paras.firstWhere((p) => p.plainText.startsWith('الاسم'));
      expect(name.plainText, 'الاسم: حمزة عطية جاسم');
      expect(name.runs.first.bold, isTrue);
      expect(name.runs.last.bold, isFalse);
      final en = paras.firstWhere((p) => p.plainText == 'English line');
      expect(en.align, DocAlign.center);
      final t = d.blocks.whereType<DocTable>().single;
      expect(t.rows.length, 2);
      expect(t.rows[1].map((c) => c.plainText).toList(), ['علي حسين', '123456', 'نقيب']);
      expect(d.plainText, contains('السطر الأخير'));
    });

    test('فقرة عربية bidi مع توسيط وتسطير وحجم', () {
      final d = parseDocx(fx('rtl.docx'));
      final p = d.blocks.whereType<DocParagraph>().first;
      expect(p.rtl, isTrue);
      expect(p.align, DocAlign.center);
      expect(p.plainText, 'فقرة عربية مسطرة');
      expect(p.runs.last.underline, isTrue);
      expect(p.runs.last.sizePt, 14);
    });
  });

  group('جداول وورد', () {
    test('عرض الأعمدة من الشبكة + اتجاه عربي + دمج أفقي', () {
      final d = parseDocx(fx('table_rtl.docx'));
      final t = d.blocks.whereType<DocTable>().single;
      expect(t.rtl, isTrue);
      expect(t.gridWidths, [567, 2835, 1701]);
      expect(t.gridCount, 3);
      expect(t.rows[0].map((c) => c.plainText).toList(), ['ت', 'الوحدة', 'الموقع']);
      expect(t.rows[1].length, 2);
      expect(t.rows[1][0].span, 2);
      expect(t.rows[1][0].plainText, 'مدمجة');
      expect(t.rows[1][1].gridStart, 2);
    });
  });

  group('بوربوينت', () {
    test('الشرائح بالترتيب مع العناوين', () {
      final pres = parsePptx(fx('sample.pptx'));
      expect(pres.slides.length, 2);
      expect(pres.slides[0].title, 'الشريحة الأولى');
      final body = pres.slides[0].items.whereType<SlideText>().where((t) => !t.isTitle).map((t) => t.text);
      expect(body, ['نقطة أولى', 'نقطة ثانية']);
      expect(pres.slides[1].title, 'Second slide');
    });
  });

  group('CSV والنصوص', () {
    test('ترميز ويندوز العربي + فاصل منقوطة + تنصيص', () {
      final rows = parseCsv(decodeText(fx('arabic_cp1256.csv')));
      expect(rows, [
        ['الاسم', 'الرقم'],
        ['علي; حسين', '5'],
      ]);
    });

    test('UTF-8 مع BOM وأسطر داخل الحقل', () {
      final bytes = Uint8List.fromList([0xEF, 0xBB, 0xBF, ...'a,"b\nc",d\n1,2,3'.codeUnits]);
      expect(parseCsv(decodeText(bytes)), [
        ['a', 'b\nc', 'd'],
        ['1', '2', '3'],
      ]);
    });
  });

  group('نوع الملف', () {
    test('من الامتداد ومن المحتوى', () {
      expect(detectKind('a.PDF', Uint8List(0)), FileKind.pdf);
      expect(detectKind('بدون_امتداد', fx('sample.docx')), FileKind.word);
      expect(detectKind('x', fx('sample.xlsx')), FileKind.excel);
      expect(detectKind('x', fx('sample.pptx')), FileKind.powerpoint);
      expect(detectKind('old.doc', Uint8List(0)), FileKind.legacyOffice);
      expect(detectKind('old.xls', Uint8List(0)), FileKind.excel);
      expect(detectKind('p.jpeg', Uint8List(0)), FileKind.image);
    });
  });
}
