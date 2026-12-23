import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/batch/batch_edit.dart';
import 'package:nexa/core/tables/docx_builder.dart';
import 'package:nexa/core/tables/table_source.dart';
import 'package:nexa/core/tables/table_writer.dart';

TableFile load(String n) => loadTableFile(n, File('test/fixtures/$n').readAsBytesSync());

void main() {
  final out = Directory('build/test_out')..createSync(recursive: true);

  test('تعديل جماعي: الخلية كاملة مع تجاهل اختلاف الكتابة', () {
    final f = load('target.xlsx');
    final hits = findReplace(f, 'نقيب', 'رائد');
    expect(hits.length, 2);
    final x = applyEdits(f, hitsToEdits(hits));
    File('${out.path}/batch.xlsx').writeAsBytesSync(x);
    final rows = loadTableFile('b.xlsx', x).sheets.first.rows;
    expect(rows[1][3], 'رائد');
    expect(rows[2][3], 'رائد');
    expect(rows[3][3], 'رائد'); // كانت رائد أصلاً
    expect(rows[4][3], 'جندي');
  });

  test('تعديل جماعي: حمزه = حمزة، وحصر بعمود', () {
    final f = load('target.xlsx');
    expect(findReplace(f, 'حمزة عطية جاسم', 'X').length, 1);
    expect(findReplace(f, 'حمزة عطية جاسم', 'X', normalized: false).length, 0);
    expect(findReplace(f, '199012345678', 'Y', field: 'name').length, 0);
    expect(findReplace(f, '199012345678', 'Y', field: 'stat').length, 1);
  });

  test('تعديل جماعي داخل النص بالوورد', () {
    final f = load('target.docx');
    final hits = findReplace(f, 'خالد', 'خليل', wholeCell: false);
    expect(hits.single.after, 'زيد خليل');
    final d = applyEdits(f, hitsToEdits(hits));
    File('${out.path}/batch.docx').writeAsBytesSync(d);
    expect(docxTables(d).single.rows[2][0], 'زيد خليل');
  });

  test('إنشاء وورد بجدول عربي', () {
    final d = buildDocx(title: 'كشف', paragraphs: ['سطر أول', 'English'], table: [
      ['الاسم', 'الرقم'],
      ['علي', '5'],
    ]);
    File('${out.path}/built.docx').writeAsBytesSync(d);
    final t = docxTables(d).single;
    expect(t.rows, [
      ['الاسم', 'الرقم'],
      ['علي', '5'],
    ]);
  });

  test('استبدال جزء من النص يتجاهل اختلاف الكتابة ويبقي الباقي حرفياً', () {
    expect(replaceNormalized('السيد أحمد علي', 'احمد', 'محمد'), 'السيد محمد علي');
    expect(replaceNormalized('مُحَمَّد جاسم', 'محمد', 'علي'), 'علي جاسم');
    expect(replaceNormalized('فاطمة وفاطمه', 'فاطمه', 'زينب'), 'زينب وزينب');
    expect(replaceNormalized('رقم ١٢٣ هنا', '123', '456'), 'رقم 456 هنا');
    expect(replaceNormalized('عريف', 'نقيب', 'رائد'), isNull);
  });

  test('سيناريو كامل: تغييرين سوة على إكسل ووورد وCSV، وكل ملف ينحفظ بنوعه ويتقرا صح', () {
    final csv = loadTableFile('list.csv',
        Uint8List.fromList(utf8.encode('الاسم,الرتبة,المحافظة\nزيد خالد,نقيب,بغداد\nعلي حسن,جندي,بغداد\n')));
    final files = [load('target.xlsx'), load('target.docx'), csv];
    var total = 0;
    for (final f in files) {
      final hits = [
        ...findReplace(f, 'نقيب', 'رائد'),
        ...findReplace(f, 'بغداد', 'البصرة'),
      ];
      total += hits.length;
      final bytes = applyEdits(f, hitsToEdits(hits));
      final ext = outputExtension(f, bytes);
      final back = loadTableFile('out.$ext', bytes);
      final cells = [for (final sh in back.sheets) for (final r in sh.rows) ...r];
      if (hits.any((h) => h.before == 'نقيب')) {
        expect(cells.contains('نقيب'), isFalse, reason: '${f.name}: نقيب كلها تغيرت');
        expect(cells.contains('رائد'), isTrue);
      }
      if (f == csv) {
        expect(ext, 'csv');
        expect(back.sheets.first.rows[1], ['زيد خالد', 'رائد', 'البصرة']);
        expect(back.sheets.first.rows[2], ['علي حسن', 'جندي', 'البصرة']);
      }
    }
    expect(total, greaterThanOrEqualTo(5));
  });
}
