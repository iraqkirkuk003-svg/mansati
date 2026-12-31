import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/checker/checker.dart';
import 'package:nexa/core/history/op_log.dart';
import 'package:nexa/core/tables/table_source.dart';

void main() {
  test('أسماء الخلايا مثل إكسل', () {
    expect(cellName(0, 0), 'A1');
    expect(cellName(9, 2), 'C10');
    expect(cellName(0, 25), 'Z1');
    expect(cellName(0, 26), 'AA1');
    expect(cellName(4, 701), 'ZZ5');
    expect(cellName(0, 702), 'AAA1');
  });

  test('وصف التعديلات: القيمة القديمة ← الجديدة، والتظليل فقط، والجداول جنب بعض', () {
    final f = TableFile(name: 'جرد.xlsx', kind: SourceKind.xlsx, bytes: Uint8List(0), sheets: [
      TableSheet(name: 'الأولى', index: 0, rows: [
        ['الرتبة', 'الاسم'],
        ['عريف', 'علي'],
      ]),
      TableSheet(name: 'الثانية', index: 1, colOffset: 3, rows: [
        ['المحافظة'],
        [''],
      ]),
    ]);
    final d = describeEdits(f, [
      CellEdit(sheetIndex: 0, row: 1, col: 0, value: 'ن ض/6'),
      CellEdit(sheetIndex: 0, row: 1, col: 1, value: 'علي', keepValue: true),
      CellEdit(sheetIndex: 1, row: 1, col: 3, value: 'بابل'),
    ]);
    expect(d[0], 'جرد.xlsx • الأولى • A2: عريف ← ن ض/6');
    expect(d[1], 'جرد.xlsx • الأولى • B2: تظليل فقط (علي)');
    expect(d[2], 'جرد.xlsx • الثانية • D2: (فارغ) ← بابل');
  });

  test('السجل: إضافة، حفظ وقراءة من جديد، تراجع، حد أقصى للعمليات', () async {
    final dir = Directory.systemTemp.createTempSync('oplog');
    final file = File('${dir.path}/op_log.json');
    final log = OpLog(file);
    final e = await log.add('تصحيح ملف', [('id1', 'جرد (مصحح).xlsx')], changes: ['أ', 'ب']);
    await log.markUndone(e);
    final again = await OpLog(file).entries();
    expect(again.single.title, 'تصحيح ملف');
    expect(again.single.outputs.single, ('id1', 'جرد (مصحح).xlsx'));
    expect(again.single.changes, ['أ', 'ب']);
    expect(again.single.undone, isTrue);
    for (var i = 0; i < OpLog.maxEntries + 20; i++) {
      await log.add('عملية $i', const []);
    }
    final all = await OpLog(file).entries();
    expect(all.length, OpLog.maxEntries);
    expect(all.first.title, 'عملية ${OpLog.maxEntries + 19}');
    // ملف تالف ما يوقف البرنامج
    file.writeAsStringSync('{broken');
    expect(await OpLog(file).entries(), isEmpty);
  });

  test('السجل: عمليات كثيرة معاً لا تتصادم ولا يضيع منها شيء', () async {
    final file = File('${Directory.systemTemp.createTempSync('oplog2').path}/op_log.json');
    final log = OpLog(file);
    await log.add('الأولى', const []);
    await Future.wait([for (var i = 0; i < 30; i++) log.add('معاً $i', const [])]);
    expect((await OpLog(file).entries()).length, 31);
    expect(file.parent.listSync().length, 1, reason: 'لا ملف مؤقتاً متروكاً');
  });

  test('تغييرات كثيرة جداً تنقص ويبقى سطر يقول كم باقي', () async {
    final dir = Directory.systemTemp.createTempSync('oplog2');
    final log = OpLog(File('${dir.path}/l.json'));
    final e = await log.add('كبير', const [], changes: [for (var i = 0; i < OpLog.maxChanges + 5; i++) '$i']);
    expect(e.changes.length, OpLog.maxChanges + 1);
    expect(e.changes.last, contains('5'));
  });
}
