import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/checker/checker.dart';
import 'package:nexa/core/convert/office_convert.dart';
import 'package:nexa/core/normalize.dart';
import 'package:nexa/core/ooxml/spreadsheet.dart';
import 'package:nexa/core/tables/table_source.dart';
import 'package:nexa/core/tables/table_writer.dart';

TableFile load(String n) => loadTableFile(n, File('test/fixtures/$n').readAsBytesSync());

void main() {
  test('الأسماء المتشابهة بالكتابة تنحسب نفس الاسم', () {
    const same = [
      ('حمزة', 'حمزه'),
      ('عبد الأمير', 'عبدالامير'),
      ('عبد الأمير', 'عبدالأمير'),
      ('عبدالله', 'عبد الله'),
      ('عبد اللة', 'عبدالله'),
      ('أحمد', 'احمد'),
      ('إسراء', 'اسراء'),
      ('آمنة', 'امنه'),
      ('مصطفى', 'مصطفي'),
      ('عيسى', 'عيسي'),
      ('علي', 'علی'),
      ('رائد', 'رايد'),
      ('عائشة', 'عايشه'),
      ('مؤيد', 'مويد'),
      ('فاطمة الزهراء', 'فاطمه الزهراء'),
      ('مُحَمَّد', 'محمد'),
      ('زينـــب', 'زينب'),
      ('سعدون  ضاري   بخيت', 'سعدون ضاري بخيت'),
      ('گاطع', 'كاطع'),
      ('چاسب', 'جاسب'),
      ('کریم', 'كريم'),
      ('ابو بكر', 'أبوبكر'),
      ('٨١١٥٨٨١٣', '81158813'),
      ('۸۱۱۵۸۸۱۳', '81158813'),
      ('نائب ضابط', 'نائب  ضابط'),
      ('ن.ض', 'ن ض'),
    ];
    for (final (a, b) in same) {
      expect(compareKey(a), compareKey(b), reason: '$a = $b');
      expect(sameValue(a, b), isTrue, reason: '$a = $b');
    }
    const different = [
      ('حمزة عطية جاسم', 'حمزة عطية كاظم'),
      ('علي', 'علاء'),
      ('محمد', 'محمود'),
      ('81158813', '81133118'),
      ('نقيب', 'رائد'),
    ];
    for (final (a, b) in different) {
      expect(sameValue(a, b), isFalse, reason: '$a ≠ $b');
    }
  });

  test('ملفات حقيقية: مرجع إكسل معقد ويه إكسل قديم بترتيب ثاني', () {
    final ref = load('real_ref.xlsx');
    final target = load('real_target.xls');
    // العناوين بالسطر الصح رغم العنوان المدموج والعناوين بسطرين
    final rs = ref.sheets.first;
    expect(rs.frame.headerRow, 3);
    expect(rs.frame.fields, containsAll(['name', 'stat', 'address', 'rank', 'jobno', 'salary']));
    expect(ref.sheets.firstWhere((s) => s.name == 'حسابات').hidden, isTrue);
    expect(target.sheets.single.frame.headerRow, 2);

    final recs = collectReference([ref]);
    expect(recs.where((r) => r.values['name'] == 'المجموع'), isEmpty, reason: 'سطر المجموع مو شخص');
    expect(recs.where((r) => r.source.contains('حسابات')), isEmpty, reason: 'الورقة المخفية ما تدخل');
    expect(recs.first.values['stat'], '81158813', reason: 'الرقم بدون .0');
    expect(recs.first.values['jobno'], '00451', reason: 'الأصفار بالبداية تبقى');

    final rep = runCheck([ref], [target], options: const CheckOptions(keyFields: ['stat']));
    final s = rep.sheets.single;
    final byName = {for (final r in s.rows) r.key: r};
    RowResult row(String stat) => byName.entries.firstWhere((e) => matchKey('stat', e.key) == stat).value;
    expect(row('81158813').status, RowStatus.match, reason: 'رقم عشري 81158813.0');
    expect(row('81753645').status, RowStatus.match, reason: 'عبدالامير = عبد الأمير');
    expect(row('86568151').status, RowStatus.diff, reason: 'الرتبة مختلفة');
    expect(row('86568151').diffs.where((d) => !d.spellingOnly).map((d) => d.field), ['rank']);
    expect(row('86568151').diffs.firstWhere((d) => d.field == 'rank').reference, 'نقيب');
    expect(row('78114170').status, RowStatus.match, reason: 'أرقام عربية + تطويل + عبدالرضا');
    expect(row('92210399').status, RowStatus.conflict, reason: 'رقم غلط والاسم ثلاثي من رباعي');
    expect(row('99999999').status, RowStatus.missing);
    expect(row('84884472').status, RowStatus.match, reason: 'تشكيل بالاسم');
    expect(s.rows.length, 7, reason: 'الصف الفارغ ما ينحسب');
    expect(rep.refNotFound, isEmpty, reason: 'كل أشخاص المرجع انلگوا');

    // التطبيق: الرتبة والاسم (الكتابة حسب المرجع) → نفس ملف xls مظلل
    final edits = buildCorrections(rep, fields: {'rank', 'name'});
    final cells = edits.values.single;
    expect(cells.any((e) => e.value == 'نقيب'), isTrue);
    expect(cells.any((e) => e.value == 'عبد الأمير ثامر راضي حمدان'), isTrue, reason: 'الكتابة تتصحح حسب المرجع');
    expect(cells.any((e) => e.value.contains('99999999')), isFalse);
    final out = applyEdits(target, cells);
    final again = parseSpreadsheet(out).sheets.first.rows;
    expect(again[5][0], 'نقيب', reason: 'رتبة علي حسين صارت نقيب');
    expect(again[4][1], 'عبد الأمير ثامر راضي حمدان');
    expect(again[8][1], 'كريم ناصر حمود', reason: 'الي ما موجود بالمرجع ما ينلمس');
    Directory('build/test_out').createSync(recursive: true);
    File('build/test_out/real_target.xls__corrected.xls').writeAsBytesSync(out);
  });

  test('تحويل الملفات الحقيقية بدون ما يضيع رقم', () {
    final t = spreadsheetTables(File('test/fixtures/real_ref.xlsx').readAsBytesSync());
    expect(t.map((x) => x.$1), ['رواتب كانون', 'ملحق'], reason: 'المخفية ما تتحول');
    final d = tablesToDocx('رواتب', t);
    final back = docxTables(d);
    final flat = back.first.rows.expand((r) => r).toList();
    expect(flat, containsAll(['81158813', '00451', 'عبد الأمير ثامر راضي حمدان', 'كركوك - حي العسكري']));
    expect(flat.any((c) => c.contains('81158813.0')), isFalse);
    final x = tablesToXlsx(docxToTables(d));
    final rows = parseSpreadsheet(x).sheets.first.rows.expand((r) => r).toList();
    expect(rows, containsAll(['81158813', '00451', '1500000']), reason: 'وورد ← إكسل يرجع نفس القيم');
    Directory('build/test_out').createSync(recursive: true);
    File('build/test_out/real_ref.docx').writeAsBytesSync(d);
    File('build/test_out/real_ref_roundtrip.xlsx').writeAsBytesSync(x);
    final xls = spreadsheetTables(File('test/fixtures/real_target.xls').readAsBytesSync());
    final xd = tablesToDocx('موقف', xls);
    expect(docxTables(xd).first.rows.expand((r) => r), contains('٧٨١١٤١٧٠'), reason: 'القيمة تبقى مثل ما مكتوبة');
    File('build/test_out/real_target.pptx').writeAsBytesSync(tablesToPptx('موقف', xls));
  });
}
