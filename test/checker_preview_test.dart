import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/checker/checker.dart';
import 'package:nexa/core/tables/table_source.dart';

TableFile _t(String name, List<List<String>> rows) =>
    TableFile(name: name, kind: SourceKind.csv, bytes: Uint8List(0), sheets: [TableSheet(name: name, index: 0, rows: rows)]);

void main() {
  // المرجع غلط بعنوان شخص (1002) والملف صح؛ ورقم 1003 بالملف ناقص حرف بالاسم
  final ref = _t('مرجع', [
    ['الرقم الإحصائي', 'الاسم', 'العنوان'],
    ['1001', 'علي حسين', 'بغداد'],
    ['1002', 'حسن كاظم', 'البصره خطا'],
    ['1003', 'زيد عادل', 'النجف'],
  ]);
  final file = _t('ملف', [
    ['الرقم الإحصائي', 'الاسم', 'العنوان'],
    ['1001', 'علي حسن', 'بغداد'],
    ['1002', 'حسن كاظم', 'البصرة'],
    ['1003', 'زيد عادل', 'كربلاء'],
  ]);

  test('المعاينة: إلغاء تصحيح خلية وحدة (المرجع غلط والملف صح) والباقي يتصحح', () {
    final rep = runCheck([ref], [file]);
    final all = selectCorrections(rep);
    final ids = {for (final (s, r, d) in all) cellId(s, r, d)};
    final wrongRef = all.firstWhere((x) => x.$2.key.contains('1002') && x.$3.field == 'address');
    final id = cellId(wrongRef.$1, wrongRef.$2, wrongRef.$3);
    expect(ids, contains(id));

    final edits = buildCorrections(rep, excluded: {id})[file]!;
    expect(edits.any((e) => e.row == 2 && e.value.contains('خطا')), isFalse, reason: 'الخلية الملغية تبقى مثل الملف');
    expect(edits.any((e) => e.row == 1), isTrue, reason: 'باقي التصحيحات تبقى');
    expect(edits.any((e) => e.row == 3 && e.value == 'النجف'), isTrue);
  });

  test('المعاينة: إضافة تصحيح خلية ما مشمولة بالاختيارات (حقل مو مختار)', () {
    final rep = runCheck([ref], [file]);
    final addr = selectCorrections(rep).firstWhere((x) => x.$2.key.contains('1003') && x.$3.field == 'address');
    final id = cellId(addr.$1, addr.$2, addr.$3);
    // الاسم بس مختار: العنوان ما يتصحح...
    expect(buildCorrections(rep, fields: {'name'})[file]!.any((e) => e.row == 3), isFalse);
    // ...إلا الخلية الي ضفتها بنفسك
    final e = buildCorrections(rep, fields: {'name'}, forced: {id})[file]!;
    expect(e.where((x) => x.row == 3).map((x) => x.value), ['النجف']);
    expect(e.any((x) => x.row == 1), isTrue);
  });
}
