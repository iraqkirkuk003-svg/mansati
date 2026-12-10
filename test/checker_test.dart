import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mansati/core/checker/checker.dart';
import 'package:mansati/core/normalize.dart';
import 'package:mansati/core/ooxml/package.dart';
import 'package:mansati/core/tables/table_source.dart';
import 'package:mansati/core/tables/table_writer.dart';

Uint8List fx(String name) => File('test/fixtures/$name').readAsBytesSync();
TableFile load(String name) => loadTableFile(name, fx(name));

void main() {
  final outDir = Directory('build/test_out')..createSync(recursive: true);

  group('توحيد الكتابة', () {
    test('الهمزات والتاء المربوطة والياء والمسافات والأرقام', () {
      expect(compareKey('حمزة'), compareKey('حمزه'));
      expect(compareKey('عطية'), compareKey('عطيه'));
      expect(compareKey('عبد الأمير'), compareKey('عبدالامير'));
      expect(compareKey('أحمد'), compareKey('احمد'));
      expect(compareKey('علی'), compareKey('علي'));
      expect(compareKey('١٢٣'), '123');
      expect(compareKey('مُحَمَّد'), compareKey('محمد'));
      expect(sameValue('1001', '1001.0'), isTrue);
      expect(sameValue('نقيب', 'ملازم'), isFalse);
    });

    test('أسماء الأعمدة', () {
      expect(canonicalField('الرقم الاحصائي'), 'stat');
      expect(canonicalField('رقم إحصائي'), 'stat');
      expect(canonicalField('الاسم الثلاثي'), 'name');
      expect(canonicalField('الرتبه'), 'rank');
      expect(canonicalField('الرقم الوظيفي'), 'jobno');
      expect(canonicalField('ت'), 'seq');
      expect(canonicalField('رقم الهيكل'), 'chassis');
      expect(canonicalField('الصنف'), 'class');
      expect(canonicalField('محافظة السكن'), 'gov');
    });
  });

  group('المدقق', () {
    test('اكتشاف صف العناوين بعد سطر عنوان', () {
      final ref = load('ref.xlsx');
      expect(ref.sheets.first.frame.headerRow, 1);
      expect(ref.sheets.first.frame.fields, ['seq', 'name', 'stat', 'rank', 'jobno']);
    });

    test('إكسل ويه مرجع إكسل: مطابق، اختلاف، تعارض، ناقص، وموجود بالمرجع بس', () {
      final report = runCheck([load('ref.xlsx')], [load('target.xlsx')]);
      final s = report.sheets.single;
      expect(s.keyField, 'stat');
      final byRow = {for (final r in s.rows) r.row: r};
      expect(byRow[1]!.status, RowStatus.match);
      expect(byRow[1]!.diffs.single.spellingOnly, isTrue);
      expect(byRow[1]!.diffs.single.reference, 'حمزة عطية جاسم');
      expect(byRow[2]!.status, RowStatus.diff);
      final rank = byRow[2]!.diffs.firstWhere((d) => d.field == 'rank');
      expect(rank.target, 'نقيب');
      expect(rank.reference, 'ملازم');
      expect(byRow[3]!.status, RowStatus.conflict);
      expect(byRow[3]!.diffs.any((d) => d.field == 'stat' && d.reference == '199012345680'), isTrue);
      expect(byRow[4]!.status, RowStatus.missing);
      expect(report.refNotFound.map((r) => r.values['name']), ['زيد خالد']);
    });

    test('التصحيح على إكسل يحافظ على الملف ويغير الخلايا الصح بس', () {
      final target = load('target.xlsx');
      final report = runCheck([load('ref.xlsx')], [target]);
      final edits = buildCorrections(report)[target]!;
      expect(edits.length, 3); // اسمين (كتابة) + رتبة
      final out = applyEdits(target, edits);
      File('${outDir.path}/corrected.xlsx').writeAsBytesSync(out);
      final again = loadTableFile('corrected.xlsx', out).sheets.first.rows;
      expect(again[1][1], 'حمزة عطية جاسم');
      expect(again[2][1], 'عبد الأمير كاظم');
      expect(again[2][3], 'ملازم');
      expect(again[3][2], '199012345699'); // التعارض ما ينطبق تلقائياً
      expect(again[4][1], 'سعد ماجد');
      // التظليل موجود
      final pkg = OoxmlPackage(out);
      final styles = pkg.xml('xl/styles.xml')!.toXmlString();
      expect(styles.contains('FFFFFF00'), isTrue);
      // بعد التصحيح التدقيق ما يطلع اختلافات (عدا التعارض والناقص)
      final re = runCheck([load('ref.xlsx')], [loadTableFile('c.xlsx', out)]).sheets.single;
      expect(re.count(RowStatus.diff), 0);
      expect(re.rows.where((r) => r.diffs.any((d) => d.spellingOnly)).length, 0);
    });

    test('وورد: مرجع إكسل، أرقام هندية، وتصحيح بنفس تنسيق الخلية', () {
      final target = load('target.docx');
      final report = runCheck([load('ref.xlsx')], [target]);
      final s = report.sheets.single;
      expect(s.keyField, 'stat');
      final r1 = s.rows.firstWhere((r) => r.row == 1);
      expect(r1.status, RowStatus.diff);
      expect(r1.diffs.single.field, 'rank');
      final r2 = s.rows.firstWhere((r) => r.row == 2);
      expect(r2.status, RowStatus.match);
      final out = applyEdits(target, buildCorrections(report)[target]!);
      File('${outDir.path}/corrected.docx').writeAsBytesSync(out);
      final t = docxTables(out).single;
      expect(t.rows[1][2], 'نقيب'); // رتبة المرجع
      expect(t.rows[2][0], 'زيد خالد');
      final xml = OoxmlPackage(out).xml('word/document.xml')!;
      final tc = descendantsNamed(descendantsNamed(xml, 'tr').elementAt(1), 'tc').elementAt(2);
      expect(descendantsNamed(tc, 'b').isNotEmpty, isTrue); // العريض باقي
      expect(descendantsNamed(tc, 'shd').isNotEmpty, isTrue); // مظلل
    });

    test('CSV مطابق تماماً', () {
      final report = runCheck([load('ref.xlsx')], [load('target.csv')]);
      final s = report.sheets.single;
      expect(s.rows.single.status, RowStatus.match);
      expect(s.rows.single.diffs, isEmpty);
    });

    test('كتابة CSV مع BOM وتنصيص', () {
      final b = encodeCsv([
        ['a', 'b,c'],
        ['"x"', 'y'],
      ]);
      expect(b.sublist(0, 3), [0xEF, 0xBB, 0xBF]);
      expect(String.fromCharCodes(b.sublist(3)), 'a,"b,c"\r\n"""x""",y');
    });
  });
}
