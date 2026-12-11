import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/checker/checker.dart';
import 'package:nexa/core/tables/table_source.dart';
import 'package:nexa/core/tables/table_writer.dart';
import 'package:nexa/core/tables/xlsx_builder.dart';

/// ملفات كبيرة (آلاف الصفوف): التدقيق والتصحيح يخلصون بوقت معقول وبدون أخطاء.
void main() {
  const n = 6000;
  const ranks = ['عريف', 'ن ض/5', 'ن ض/6', 'رئيس عرفاء', 'نائب عريف'];
  const govs = ['بغداد', 'البصرة', 'نينوى', 'كركوك', 'بابل', 'كربلاء'];
  List<String> person(int i) => ['${50000000 + i}', 'شخص رقم $i بن فلان', ranks[i % ranks.length], govs[i % govs.length]];

  test('$n صف: تدقيق ملف ضد مرجع، و200 فرق يتصحح بالضبط', () {
    final header = ['الرقم الإحصائي', 'الاسم', 'الرتبة', 'المحافظة'];
    final refRows = [header, for (var i = 0; i < n; i++) person(i)];
    final tgtRows = [
      header,
      for (var i = 0; i < n; i++)
        if (i % 30 == 0) [person(i)[0], person(i)[1], 'جندي', person(i)[3]] else person(i),
    ];
    final sw = Stopwatch()..start();
    final ref = loadTableFile('مرجع.xlsx', buildXlsx([('المرجع', refRows)]));
    final tgt = loadTableFile('ملف.xlsx', buildXlsx([('الملف', tgtRows)]));
    final rep = runCheck([ref], [tgt]);
    final edits = buildCorrections(rep)[tgt]!;
    expect(edits.length, n ~/ 30);
    final out = applyEdits(tgt, edits);
    final again = loadTableFile('مصحح.xlsx', out);
    final rep2 = runCheck([ref], [again]);
    expect(rep2.sheets.single.rows.where((r) => r.diffs.any((d) => !d.spellingOnly)), isEmpty);
    expect(again.sheets.single.rows.length, n + 1);
    sw.stop();
    // ignore: avoid_print
    print('$n صف: ${sw.elapsedMilliseconds} ms');
    expect(sw.elapsed.inSeconds, lessThan(60));
  });
}
