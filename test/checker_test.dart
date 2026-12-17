import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/checker/checker.dart';
import 'package:nexa/core/normalize.dart';
import 'package:nexa/core/ooxml/package.dart';
import 'package:nexa/core/ooxml/spreadsheet.dart' show isLegacyXls;
import 'package:nexa/core/tables/table_source.dart';
import 'package:nexa/core/tables/table_writer.dart';

Uint8List fx(String name) => File('test/fixtures/$name').readAsBytesSync();
TableFile load(String name) => loadTableFile(name, fx(name));

void main() {
  final outDir = Directory('build/test_out')..createSync(recursive: true);

  group('توحيد الكتابة', () {
    test('غلط قراءة الصور: فرق حرف أو حرفين مشكوك فيه، والفرق الكبير حقيقي', () {
      expect(likelyMisread('كاظم ناصر حميد سالم', 'كاطم ناصر حميد سالم'), isTrue);
      expect(likelyMisread('صلاح الدين', 'ملاح الدين'), isTrue);
      expect(likelyMisread('نائب عريف', 'ناخب عريف'), isTrue);
      expect(likelyMisread('عريف', 'ن ض/6'), isFalse);
      expect(likelyMisread('بابل', 'كربلاء'), isFalse);
    });
    test('المحافظات المعروفة: اللقب بعمود المحافظة مو محافظة', () {
      for (final g in ['بغداد', 'البصرة', 'نينوى', 'أربيل', 'السليمانية', 'دهوك', 'كركوك', 'ديالى', 'الأنبار',
        'صلاح الدين', 'بابل', 'كربلاء', 'النجف الأشرف', 'الديوانية', 'واسط', 'ميسان', 'المثنى', 'ذي قار',
        'الناصرية', 'حلبجة', 'القادسية', 'التأميم', 'الموصل', 'محافظة بغداد']) {
        expect(isKnownGov(g), isTrue, reason: g);
      }
      expect(isKnownGov('التميمي'), isFalse);
      expect(isKnownGov('الجبوري'), isFalse);
    });
    test('المحافظات: الاسم القديم والجديد و"محافظة" والألقاب', () {
      expect(govKey('الديوانية'), govKey('القادسية'));
      expect(govKey('قادسية'), govKey('الديوانية'));
      expect(govKey('كربلاء المقدسة'), govKey('كربلاء'));
      expect(govKey('النجف الاشرف'), govKey('نجف'));
      expect(govKey('كركوك'), govKey('التأميم'));
      expect(govKey('محافظـــــة بغداد'), govKey('بغداد'));
      expect(govKey('البصره'), govKey('بصرة'));
      expect(govKey('موصل'), govKey('نينوى'));
      expect(govKey('الرمادي'), govKey('الانبار'));
      expect(govKey('الأنبار'), govKey('رمادي'));
      expect(govKey('الحلة'), govKey('بابل'));
      expect(govKey('الكوت'), govKey('واسط'));
      expect(govKey('العمارة'), govKey('ميسان'));
      expect(govKey('السماوة'), govKey('المثنى'));
      expect(govKey('الناصرية'), govKey('ذي قار'));
      expect(govKey('بعقوبة'), govKey('ديالى'));
      expect(govKey('تكريت'), govKey('صلاح الدين'));
      expect(govKey('بابل') == govKey('بغداد'), isFalse);
      expect(isBlankValue(' null '), isTrue);
    });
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
      // قراءة صورة غلط للعنوان
      expect(canonicalField('الرقم الاحواضي'), 'stat');
      expect(canonicalField('الرقم الاحصاي'), 'stat');
      expect(canonicalField('الوظيفة'), startsWith('h:'));
      expect(canonicalField('الاجمالي'), startsWith('h:'));
      expect(canonicalField('الاستقطاعات'), startsWith('h:'));
      expect(canonicalField('الراتب الاسمي'), 'salary');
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

    test('ظلل بس بدون تصحيح: القيم تبقى والخلايا المختلفة تتلون (إكسل ووورد والإكسل القديم)', () {
      final target = load('target.xlsx');
      final report = runCheck([load('ref.xlsx')], [target]);
      final edits = buildCorrections(report, markOnly: true)[target]!;
      expect(edits.every((e) => e.keepValue), isTrue);
      final out = applyEdits(target, edits);
      File('${outDir.path}/marked.xlsx').writeAsBytesSync(out);
      final before = target.sheets.first.rows, after = loadTableFile('m.xlsx', out).sheets.first.rows;
      for (var r = 0; r < before.length; r++) {
        expect(after[r], before[r], reason: 'الصف ${r + 1} لازم يبقى مثل ما هو');
      }
      expect(OoxmlPackage(out).xml('xl/styles.xml')!.toXmlString().contains('FFFFFF00'), isTrue);
      // بدون تظليل وبدون تصحيح = ماكو تغيير
      final docx = load('target.docx');
      final dr = runCheck([load('ref.xlsx')], [docx]);
      final dout = applyEdits(docx, buildCorrections(dr, markOnly: true)[docx]!);
      expect(docxTables(dout).single.rows, docxTables(docx.bytes).single.rows);
      expect(descendantsNamed(OoxmlPackage(dout).xml('word/document.xml')!, 'shd').isNotEmpty, isTrue);
      final x = load('legacy.xls');
      final xr = runCheck([load('ref.xlsx')], [x]);
      final xout = applyEdits(x, buildCorrections(xr, markOnly: true)[x]!);
      final xs = loadTableFile('x.xls', xout).sheets.firstWhere((s) => s.name == 'الموقف').rows;
      expect(xs[2][3], x.sheets.firstWhere((s) => s.name == 'الموقف').rows[2][3]);
    });

    test('إكسل قديم منسق: التصحيح بنفس الملف xls، التنسيق والدمج والقيم الثانية باقية', () {
      final x = load('formatted.xls');
      expect(x.kind, SourceKind.xls);
      final sheet = x.sheets.first;
      final edits = [
        CellEdit(sheetIndex: 0, row: 3, col: 3, value: 'عبد الأمير كاظم'),
        CellEdit(sheetIndex: 0, row: 2, col: 2, value: sheet.rows[2][2], keepValue: true),
        CellEdit(sheetIndex: 0, row: 4, col: 2, value: '89161072'),
        CellEdit(sheetIndex: 0, row: 5, col: 4, value: 'نينوى'),
      ];
      final out = applyEdits(x, edits);
      expect(isLegacyXls(out), isTrue);
      expect(outputExtension(x, out), 'xls');
      File('${outDir.path}/formatted.xls__corrected.xls').writeAsBytesSync(out);
      final again = loadTableFile('c.xls', out).sheets.first.rows;
      expect(again[3][3], 'عبد الأمير كاظم');
      expect(again[4][2], '89161072'); // الرقم يبقى رقم
      expect(again[5][4], 'نينوى');
      expect(again[0][0], sheet.rows[0][0]); // العنوان المدموج
      for (var r = 0; r < sheet.rows.length; r++) {
        for (var c = 0; c < sheet.rows[r].length; c++) {
          if ((r, c) == (3, 3) || (r, c) == (4, 2) || (r, c) == (5, 4)) continue;
          expect(again[r][c], sheet.rows[r][c], reason: 'الخلية $r,$c لازم تبقى نفسها');
        }
      }
      // بدون تعديلات: نفس القيم
      final same = applyEdits(x, const []);
      expect(loadTableFile('s.xls', same).sheets.first.rows, sheet.rows);
    });

    test('صحّح دون تظليل', () {
      final target = load('target.xlsx');
      final report = runCheck([load('ref.xlsx')], [target]);
      final out = applyEdits(target, buildCorrections(report)[target]!, highlight: false);
      expect(loadTableFile('c.xlsx', out).sheets.first.rows[2][3], 'ملازم');
      expect(OoxmlPackage(out).xml('xl/styles.xml')!.toXmlString().contains('FFFFFF00'), isFalse);
    });

    test('CSV مطابق تماماً', () {
      final report = runCheck([load('ref.xlsx')], [load('target.csv')]);
      final s = report.sheets.single;
      expect(s.rows.single.status, RowStatus.match);
      expect(s.rows.single.diffs, isEmpty);
    });

    test('خيارات التدقيق: مطابقة على حقلين، حصر الحقول، ربط يدوي، اختيار الأوراق', () {
      final ref = load('ref.xlsx');
      // مطابقة مركبة: الاسم + الرتبة
      final comp = runCheck([ref], [load('target.xlsx')],
          options: const CheckOptions(keyFields: ['name', 'rank'])).sheets.single;
      expect(comp.keyField, 'name+rank');
      expect(keyLabel(comp.keyField), 'الاسم + الرتبة');
      final byRow = {for (final r in comp.rows) r.row: r};
      expect(byRow[1]!.status, RowStatus.match); // حمزه/حمزة + نقيب
      expect(byRow[2]!.status, RowStatus.missing); // الرتبة مختلفة فما يتطابق
      // حصر المقارنة بالاسم بس: الرتبة المختلفة ما تنحسب
      final only = runCheck([ref], [load('target.xlsx')],
          options: const CheckOptions(compareFields: {'name'})).sheets.single;
      final r2 = only.rows.firstWhere((r) => r.row == 2);
      expect(r2.status, RowStatus.match);
      expect(r2.diffs.every((d) => d.field == 'name'), isTrue);
      // ربط يدوي لعمود اسمه غير معروف
      final csv = TableFile(
        name: 'x.csv',
        kind: SourceKind.csv,
        bytes: Uint8List(0),
        sheets: [
          TableSheet(name: 'x', index: 0, rows: [
            ['الاسم', 'الرقم الاحصائي', 'الدرجة'],
            ['حمزة عطية جاسم', '199012345678', 'ملازم'],
          ]),
        ],
      );
      final noMap = runCheck([ref], [csv]).sheets.single;
      expect(noMap.rows.single.status, RowStatus.match);
      final mapped = runCheck([ref], [csv],
          options: CheckOptions(columnMap: {compareKey('الدرجة'): 'rank'})).sheets.single;
      expect(mapped.rows.single.status, RowStatus.diff);
      expect(mapped.rows.single.diffs.single.reference, 'نقيب');
      // بدون أوراق مرجع = كلشي ناقص
      final none = runCheck([ref], [load('target.xlsx')], options: const CheckOptions(refSheets: {})).sheets.single;
      expect(none.rows, isEmpty); // ما ينفع يتدقق (ماكو حقول مشتركة بالمرجع)
    });

    test('إكسل قديم (xls) كملف مدقق، والتصحيح يطلع xlsx مظلل', () {
      final x = load('legacy.xls');
      expect(x.kind, SourceKind.xls);

      final report = runCheck([load('ref.xlsx')], [x]);
      final s = report.sheets.firstWhere((s) => s.sheet.name == 'الموقف');
      expect(s.keyField, 'stat');
      final r2 = s.rows.firstWhere((r) => r.row == 2);
      expect(r2.status, RowStatus.diff); // نقيب ← ملازم
      final out = applyEdits(x, buildCorrections(report)[x]!);
      // ينعدل بمكانه ويبقى xls
      expect(outputExtension(x, out), 'xls');
      File('${outDir.path}/legacy.xls__corrected.xls').writeAsBytesSync(out);
      final again = loadTableFile('c.xls', out).sheets.firstWhere((s) => s.name == 'الموقف').rows;
      expect(again[1][1], 'حمزة عطية جاسم');
      expect(again[2][3], 'ملازم');
      expect(again[1][4], '2015-03-01');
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

  group('دقة المطابقة', () {
    TableFile mem(String n, List<List<String>> rows) => TableFile(
          name: n,
          kind: SourceKind.csv,
          bytes: Uint8List(0),
          sheets: [TableSheet(name: n, index: 0, rows: rows)],
        );

    test('الرقم الإحصائي بأي شكل', () {
      expect(matchKey('stat', '81158813'), '81158813');
      expect(matchKey('stat', '81158813.0'), '81158813');
      expect(matchKey('stat', '٨١١٥٨٨١٣'), '81158813');
      expect(matchKey('stat', '0081158813'), '81158813');
      expect(matchKey('stat', '8.1158813E7'), '81158813');
      expect(matchKey('stat', ' 81 158 813 '), '81158813');
      expect(matchKey('stat', '199012345678'), '199012345678');
      expect(matchKey('stat', 'ض/8'), compareKey('ض/8'));
      expect(matchKey('name', 'عبد الأمير'), compareKey('عبدالامير'));
    });

    test('مرجع رقمي وملف نصي بأشكال مختلفة يتطابقون ويتصحح الاسم والعنوان والرتبة', () {
      final ref = mem('ref', [
        ['الرقم الاحصائي', 'الاسم الرباعي', 'الرتبة', 'عنوان السكن'],
        ['81158813', 'هاشم حميد سعدون حسوني', 'عريف', 'كركوك - الحي العسكري'],
        ['78114170', 'خالد عوده ناصر جبر', 'نائب ضابط', 'كركوك - دوميز'],
        ['1852000229', 'احمد سلمان رحيم كاظم', 'جندي', 'الحويجة'],
      ]);
      final target = mem('t', [
        ['ت', 'رقم احصائي', 'الاسم', 'الرتبه', 'السكن'],
        ['1', '81158813.0', 'هاشم حميد سعدون', 'عريف', 'كركوك'],
        ['2', '٧٨١١٤١٧٠', 'خالد عودة ناصر جبر', 'عريف', 'كركوك - دوميز'],
        ['3', '01852000229', 'احمد سلمان رحيم كاظم', 'جندي', 'الحويجه'],
      ]);
      final s = runCheck([ref], [target], options: const CheckOptions(keyFields: ['stat'])).sheets.single;
      expect(s.rows.map((r) => r.status), [RowStatus.diff, RowStatus.diff, RowStatus.match]);
      final r1 = s.rows[0].diffs.map((d) => d.field).toSet();
      expect(r1, {'name', 'address'});
      final r2 = s.rows[1].diffs.where((d) => !d.spellingOnly).map((d) => d.field).toSet();
      expect(r2, {'rank'}, reason: 'عودة/عوده فرق كتابة بس');
      // التطبيق: نختار الاسم والعنوان فقط
      final edits = buildCorrections(runCheck([ref], [target], options: const CheckOptions(keyFields: ['stat'])),
          fields: {'name', 'address'}, includeSpelling: false);
      final cells = edits.values.single.map((e) => '${e.row}:${e.col}=${e.value}').toList();
      expect(cells, ['1:2=هاشم حميد سعدون حسوني', '1:4=كركوك - الحي العسكري']);
    });

    test('المطابقة بالاسم: الثلاثي ويه الرباعي يطلع "يحتاج قرارك" مو "ما موجود"', () {
      final ref = mem('ref', [
        ['الاسم', 'الرتبة'],
        ['عبد الأمير ثامر راضي حمدان', 'نائب ضابط'],
        ['علي حسين محمد', 'رائد'],
      ]);
      final target = mem('t', [
        ['الاسم', 'الرتبة'],
        ['عبدالامير ثامر راضي', 'عريف'],
        ['علي حسين', 'رائد'],
      ]);
      final s = runCheck([ref], [target], options: const CheckOptions(keyFields: ['name'])).sheets.single;
      expect(s.rows[0].status, RowStatus.conflict);
      expect(s.rows[0].note, contains('عبد الأمير ثامر راضي حمدان'));
      expect(s.rows[1].status, RowStatus.missing, reason: 'اسم ثنائي ما يكفي للتعرف');
    });

    test('رقم إحصائي غلط بس الاسم الثلاثي موجود: يتنبه عليه', () {
      final ref = mem('ref', [
        ['الرقم الاحصائي', 'الاسم'],
        ['81753645', 'عبدالامير ثامر راضي حمدان'],
      ]);
      final target = mem('t', [
        ['الرقم الاحصائي', 'الاسم'],
        ['81100358', 'عبد الأمير ثامر راضي'],
      ]);
      final s = runCheck([ref], [target], options: const CheckOptions(keyFields: ['stat'])).sheets.single;
      expect(s.rows.single.status, RowStatus.conflict);
      expect(s.rows.single.diffs.map((d) => d.field), contains('stat'));
    });
  });
}
