import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/checker/checker.dart';
import 'package:nexa/core/normalize.dart';
import 'package:nexa/core/ooxml/spreadsheet.dart';
import 'package:nexa/core/tables/table_source.dart';
import 'package:nexa/core/tables/table_writer.dart';

TableFile load(String n) => loadTableFile(n, File('test/fixtures/$n').readAsBytesSync());

void main() {
  test('الرتب بأشكال كتابة مختلفة', () {
    const same = [
      ('ن ض/ممتازة', 'نائب ضابط / د ممتازة'),
      ('ن ض/ممتازة', 'نائب ضابط/ دممتازة'),
      ('ن ض/6', 'نائب ضابط / د 6'),
      ('ن ض/6', 'نائب ضابط/ د 6'),
      ('ر ع', 'رئيس عرفاء'),
      ('ن ع', 'نائب عريف'),
      ('ج اول', 'جندي اول'),
      ('عريف', 'عريف'),
    ];
    for (final (a, b) in same) {
      expect(rankKey(a), rankKey(b), reason: '$a = $b');
    }
    expect(rankKey('ن ض/7'), isNot(rankKey('نائب ضابط / د 8')));
    expect(rankKey('ن ض/1'), isNot(rankKey('ن ض/ممتازة')));
    expect(rankKey('عريف'), isNot(rankKey('نائب عريف')));
  });

  test('أسماء الأعمدة: الرتبة الحالية مو رتبة الملاك ولا تاريخ الرتبة', () {
    expect(canonicalField('الرتبة الحالية'), 'rank');
    expect(canonicalField('الرتبة الملاك'), 'rank_est');
    expect(canonicalField('تاريخ الرتبه الحاليه'), startsWith('h:'));
    expect(canonicalField('الوحده السابقه'), startsWith('h:'));
    expect(canonicalField('تاريخ التولد'), 'birth');
    expect(canonicalField('محافظة السكن'), 'gov');
  });

  test('مرجع بعنوان مدموج فوك عمودين: العمود الي بيه البيانات ياخذ الاسم', () {
    final s = load('blocks_ref.xlsx').sheets.single;
    final fr = s.frame;
    final col = fr.headers.lastIndexOf('المنصب');
    expect(col, 2);
    expect(fr.fields[2], 'h:${compareKey('المنصب')}');
    expect(fr.fields[1], startsWith('h:'));
    expect(fr.fields[1], isNot(fr.fields[2]));
    expect(fr.fields, containsAll(['rank', 'stat', 'name', 'gov']));
    final rec = collectReference([load('blocks_ref.xlsx')]).first;
    expect(rec.values['h:${compareKey('المنصب')}'], 'حضيرة1');
  });

  test('جرد: يقارن الرتبة الحالية، والكتابة المختلفة ما تنحسب فرق', () {
    // نقارن الرتبة والاسم بس (المنصب والتواريخ بالملفين مختلفة فعلاً)
    final rep = runCheck([load('blocks_ref.xlsx')], [load('blocks_inv.xlsx')],
        options: const CheckOptions(keyFields: ['stat'], compareFields: {'rank', 'rank_est', 'name'}));
    final rows = rep.sheets.single.rows;
    expect(rows.map((r) => r.status), [RowStatus.match, RowStatus.match, RowStatus.diff]);
    final d = rows[2].diffs.where((d) => !d.spellingOnly).single;
    expect(d.field, 'rank');
    expect(d.reference, 'ن ض/7');
    expect(rows[2].diffs.where((d) => d.field == 'rank_est'), isEmpty);
  });

  test('ورقة بجدولين جنب بعض (الوجبة الأولى | الثانية): كل جدول يتدقق والتصحيح بمكانه', () {
    final rota = load('blocks_rota.xls');
    final blocks = sheetBlocks(rota.sheets.single);
    expect(blocks.length, 2);
    expect(blocks.map((b) => b.colOffset), [0, 4]);
    expect(blocks[0].name, contains('الاولى'));
    expect(blocks[1].name, contains('الثانية'));

    final rep = runCheck([load('blocks_ref.xlsx')], [rota], options: const CheckOptions(keyFields: ['stat']));
    expect(rep.sheets.length, 2);
    final left = rep.sheets[0].rows, right = rep.sheets[1].rows;
    expect(left.map((r) => r.status), [RowStatus.match, RowStatus.match, RowStatus.match]);
    expect(right.map((r) => r.status), [RowStatus.diff, RowStatus.match, RowStatus.missing],
        reason: 'ن ض/8 ≠ ن ض/7، رئيس عرفاء = ر ع، والثالث ما موجود');
    expect(rep.refNotFound.map((r) => r.values['name']), ['علي حسين محمد كاظم']);

    final edits = buildCorrections(rep, fields: {'rank'}, includeSpelling: false).values.single;
    expect(edits.length, 1);
    expect(edits.single.col, 5, reason: 'عمود الرتبة بالجدول الثاني');
    final out = applyEdits(rota, edits);
    final back = parseSpreadsheet(out).sheets.single.rows;
    expect(back[3][5], 'ن ض/7');
    expect(back[3][1], 'ن ض/6', reason: 'الجدول الأول ما انلمس');
    Directory('build/test_out').createSync(recursive: true);
    File('build/test_out/blocks_rota.xls__corrected.xls').writeAsBytesSync(out);
  });
}
