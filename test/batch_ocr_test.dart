import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/ai/batch_ocr.dart';
import 'package:nexa/core/ai/groq_client.dart';
import 'package:nexa/core/checker/checker.dart';
import 'package:nexa/core/tables/table_source.dart';
import 'package:nexa/core/tables/table_writer.dart';

void main() {
  test('قراءتين لكل صورة: الي يختلف ينعلم غير مؤكد، وما يتصحح تلقائياً', () async {
    Future<List<List<String>>> first(Uint8List b, List<String> f) async => [
          ['الرقم الإحصائي', 'الاسم', 'المحافظة'],
          ['111111', 'كاطم جعفر', 'الديوانية'], // قراءة غلط بالاسم والمحافظة
          ['222222', 'علي حسين', 'بغداد'],
        ];
    Future<List<List<String>>> second(Uint8List b, List<String> f) async => [
          ['الرقم الإحصائي', 'الاسم', 'المحافظة'],
          ['222222', 'علي حسين', 'بغداد'], // ترتيب مختلف: المطابقة بالرقم
          ['111111', 'كاظم جعفر', 'البصرة'],
        ];
    final res = await BatchOcr(first, verify: second, sleep: (_) async {}, pause: Duration.zero)
        .run([('ص.jpg', Uint8List.fromList([1]))], ['الرقم الإحصائي', 'الاسم', 'المحافظة']);
    final merged = mergeImageTables(res);
    expect(merged.first, contains('حقول غير مؤكدة (القراءة)'));
    final row1 = merged.firstWhere((r) => r.first == '111111');
    expect(row1[3], 'الاسم، المحافظة');
    expect(merged.firstWhere((r) => r.first == '222222')[3], '');
    // الملف: الاسم والمحافظة صح والرقم الثاني مختلف حقيقي
    final ref = TableFile(name: 'مرجع', kind: SourceKind.csv, bytes: Uint8List(0), sheets: [TableSheet(name: 'صور', rows: merged, index: 0)]);
    final target = TableFile(name: 'ملف', kind: SourceKind.csv, bytes: Uint8List(0), sheets: [
      TableSheet(name: 'ملف', index: 0, rows: [
        ['الرقم الإحصائي', 'الاسم', 'المحافظة'],
        ['111111', 'كاظم جعفر', 'البصرة'],
        ['222222', 'علي حسين', 'كركوك'],
      ]),
    ]);
    final rep = runCheck([ref], [target]);
    final d1 = rep.sheets.single.rows.firstWhere((r) => r.key.contains('111111')).diffs;
    expect(d1.every((d) => d.doubtful), isTrue, reason: 'قراءة الصورة مو مؤكدة');
    final d2 = rep.sheets.single.rows.firstWhere((r) => r.key.contains('222222')).diffs;
    expect(d2.single.doubtful, isFalse, reason: 'القراءتين اتفقت: كركوك ← بغداد حقيقي');
    final edits = buildCorrections(rep)[target]!;
    expect(edits.map((e) => e.value), ['بغداد']);
  });

  test('محاكاة اللابتوب: همزة/ة/لقب بعمود المحافظة من صورة = مشكوك، والفرق الحقيقي يتصحح', () {
    final ref = TableFile(name: 'مرجع', kind: SourceKind.csv, bytes: Uint8List(0), sheets: [
      TableSheet(name: 'صور', index: 0, rows: [
        ['الرقم الإحصائي', 'الاسم', 'المحافظة', 'المصدر (الصورة)'],
        ['94998698', 'احمد عطية نوري فالح الحسني', 'ذي قار', 'ص1.jpg'],
        ['11111111', 'وليد كامل منصور إبراهيم', 'التميمي', 'ص1.jpg'],
        ['76797309', 'علي حسين', 'كربلاء', 'ص2.jpg'],
      ]),
    ]);
    final target = TableFile(name: 'ملف', kind: SourceKind.csv, bytes: Uint8List(0), sheets: [
      TableSheet(name: 'ملف', index: 0, rows: [
        ['الرقم الإحصائي', 'الاسم', 'المحافظة'],
        ['94998698', 'احمد عطيه نوري فالح الحسني', 'ذي قار'],
        ['11111111', 'وليد كامل منصور ابراهيم', 'المثنى'],
        ['76797309', 'علي حسين', 'بابل'],
      ]),
    ]);
    final rep = runCheck([ref], [target]);
    final rows = rep.sheets.single.rows;
    final spell = rows.expand((r) => r.diffs).where((d) => d.spellingOnly).toList();
    expect(spell.length, 2);
    expect(spell.every((d) => d.doubtful), isTrue, reason: 'ة/ه والهمزة من الصورة مو أكيدة');
    final gov = rows.firstWhere((r) => r.key.contains('11111111')).diffs.firstWhere((d) => d.field == 'gov');
    expect(gov.doubtful, isTrue, reason: 'التميمي مو محافظة: الصف مزحوم بالقراءة');
    final edits = buildCorrections(rep, includeSpelling: true)[target]!;
    expect(edits.map((e) => e.value), ['كربلاء']);
  });

  test('بودرة رواتب صورة: فرق الأرقام والرتب حقيقي، والاسم الي بي حرف مقروء غلط مشكوك', () {
    final ref = TableFile(name: 'مرجع', kind: SourceKind.csv, bytes: Uint8List(0), sheets: [
      TableSheet(name: 'صور', index: 0, rows: [
        ['الرقم الإحصائي', 'الاسم الكامل', 'الرتبة', 'الراتب الاسمي', 'المصدر (الصورة)'],
        ['1001', 'احمد عطيه جبار مطرل الدراجي', 'ن ض/6', '1150000', 'ص.jpg'],
        ['1002', 'امجد عبد جري عجلان الحيدري', 'ن ض/ 5', '760000', 'ص.jpg'],
        ['1003', 'علي حسين عباس خضير', 'عريف', '850000', 'ص.jpg'],
      ]),
    ]);
    final target = TableFile(name: 'ملف', kind: SourceKind.csv, bytes: Uint8List(0), sheets: [
      TableSheet(name: 'ملف', index: 0, rows: [
        ['الرقم الإحصائي', 'الاسم', 'الرتبة', 'الراتب الاسمي'],
        ['1001', 'احمد عطيه جبار مطرك', 'ن ض/6', '1150000'],
        ['1002', 'امجد عبد جري عجلان الحيدري', 'ن ض/4', '706000'],
        ['1003', 'علي حسين', 'عريف', '850000'],
      ]),
    ]);
    final rows = runCheck([ref], [target]).sheets.single.rows;
    CellDiff d(String k, String f) => rows.firstWhere((r) => r.key.contains(k)).diffs.firstWhere((x) => x.field == f);
    expect(d('1001', 'name').doubtful, isTrue, reason: 'مطرك ← مطرل: حرف، غلط قراءة محتمل');
    expect(d('1002', 'rank').doubtful, isFalse, reason: 'ن ض/4 ← ن ض/5: فرق رقم حقيقي');
    expect(d('1002', 'rank').reference, 'ن ض/5');
    expect(d('1002', 'salary').doubtful, isFalse, reason: '706000 ← 760000');
    expect(d('1003', 'name').doubtful, isFalse, reason: 'الاسم الأكمل بس، بدون حرف مختلف');
  });

  test('صورة: شخص انلگى بالاسم ورقمه يختلف: الرقم من الصورة مشكوك وما يتصحح تلقائياً', () {
    final ref = TableFile(name: 'مرجع', kind: SourceKind.csv, bytes: Uint8List(0), sheets: [
      TableSheet(name: 'صور', index: 0, rows: [
        ['الرقم الإحصائي', 'الاسم الكامل', 'المصدر (الصورة)'],
        ['10O4', 'خميس علي حسان حمادي الجنابي', 'ص.jpg'],
      ]),
    ]);
    final target = TableFile(name: 'ملف', kind: SourceKind.csv, bytes: Uint8List(0), sheets: [
      TableSheet(name: 'ملف', index: 0, rows: [
        ['الرقم الإحصائي', 'الاسم'],
        ['1004', 'خميس علي حسان حمادي الجنابي'],
      ]),
    ]);
    final rep = runCheck([ref], [target], options: const CheckOptions(fileFields: {'ملف': {'stat', 'name'}}));
    final row = rep.sheets.single.rows.single;
    expect(row.keyFix, isFalse);
    expect(row.diffs.firstWhere((d) => d.field == 'stat').doubtful, isTrue);
    expect(buildCorrections(rep)[target], isNull);
  });

  test('صورة: "ن ض/ 6" = "ن ض/6" مو تصحيح، و760,000 ينكتب 760000 مثل الملف', () {
    final ref = TableFile(name: 'مرجع', kind: SourceKind.csv, bytes: Uint8List(0), sheets: [
      TableSheet(name: 'صور', index: 0, rows: [
        ['الرقم الإحصائي', 'الرتبة', 'الراتب الاسمي', 'المصدر (الصورة)'],
        ['1001', 'ن ض/ 6', '760,000', 'ص.jpg'],
      ]),
    ]);
    final target = TableFile(name: 'ملف', kind: SourceKind.csv, bytes: Uint8List(0), sheets: [
      TableSheet(name: 'ملف', index: 0, rows: [
        ['الرقم الإحصائي', 'الرتبة', 'الراتب الاسمي'],
        ['1001', 'ن ض/6', '706000'],
      ]),
    ]);
    final diffs = runCheck([ref], [target]).sheets.single.rows.single.diffs;
    expect(diffs.map((d) => d.field), ['salary']);
    expect(diffs.single.reference, '760000');
  });

  test('الخلية بلا أرقام تاخذ شكل أرقام عمودها (عريف ← ن ض/6 مو ٦)', () {
    final f = TableFile(name: 'م.csv', kind: SourceKind.csv, bytes: Uint8List(0), sheets: [
      TableSheet(name: 'م', index: 0, rows: [
        ['الرتبة'],
        ['ن ض/5'],
        ['عريف'],
      ]),
    ]);
    final out = utf8.decode(applyEdits(f, [CellEdit(sheetIndex: 0, row: 2, col: 0, value: 'ن ض/٦')]), allowMalformed: true);
    expect(out, contains('ن ض/6'));
    expect(out, isNot(contains('٦')));
  });

  test('500 صورة: قراءة، انتظار عند الحد، حفظ وإكمال، دمج', () async {
    final dir = Directory.systemTemp.createTempSync('ocr');
    final cache = File('${dir.path}/c.json');
    var calls = 0;
    var limited = 0;
    final waits = <Duration>[];
    Future<List<List<String>>> reader(Uint8List b, List<String> f) async {
      calls++;
      final n = b.first;
      if (n == 7 && limited < 2) {
        limited++;
        throw GroqException('حد', status: 429);
      }
      if (n == 9) throw Exception('صورة غير واضحة');
      // كل صورة بيها شخصين، والأعمدة أحياناً بترتيب مختلف
      return n.isEven
          ? [
              ['الرقم الإحصائي', 'الاسم', 'الرتبة'],
              ['${1000 + n * 2}', 'شخص ${n * 2}', 'عريف'],
              ['${1001 + n * 2}', 'شخص ${n * 2 + 1}', 'نقيب'],
            ]
          : [
              ['الاسم', 'الرقم الاحصائي', 'الرتبه'],
              ['شخص ${n * 2}', '${1000 + n * 2}', 'عريف'],
              ['شخص ${n * 2 + 1}', '${1001 + n * 2}', 'نقيب'],
            ];
    }

    // 500 صورة مختلفة
    final distinct = [for (var i = 0; i < 500; i++) ('صورة $i.jpg', Uint8List.fromList([i % 256, i ~/ 256, 7]))];
    expect(distinct.length, 500);

    var b = BatchOcr(reader, cacheFile: cache, pause: Duration.zero, sleep: (d) async => waits.add(d));
    const stopAt = 120;
    var done = 0;
    final first = await b.run(distinct, const ['الرقم الإحصائي', 'الاسم', 'الرتبة'],
        onProgress: (d, t, m) => done = d, cancelled: () => done >= stopAt);
    expect(first.length, 120, reason: 'وقف بنص الشغل');
    expect(waits.where((w) => w.inSeconds >= 10).length, 2, reason: 'انتظر مرتين عند حد الاستخدام');
    expect(first.firstWhere((r) => r.name == 'صورة 7.jpg').ok, isTrue, reason: 'بعد الانتظار انقرت');
    expect(first.firstWhere((r) => r.name == 'صورة 9.jpg').error, contains('غير واضحة'));

    // يكمل من وين وقف: الـ119 المقروءة ما تنعاد
    final callsBefore = calls;
    b = BatchOcr(reader, cacheFile: cache, pause: Duration.zero, sleep: (d) async {});
    expect(b.cachedCount([for (final i in distinct) i.$2], const ['الرقم الإحصائي', 'الاسم', 'الرتبة']), 119);
    final all = await b.run(distinct, const ['الرقم الإحصائي', 'الاسم', 'الرتبة']);
    expect(all.length, 500);
    expect(calls - callsBefore, 500 - 119 + 2, reason: 'بس الباقية تنعاد (+ محاولة ثانية للصورتين الغير واضحة)');
    expect(all.where((r) => !r.ok).length, 2, reason: 'صورة 9 و 265 (نفس البايت الأول) غير واضحة');

    final merged = mergeImageTables(all);
    expect(merged.first, ['الرقم الإحصائي', 'الاسم', 'الرتبة', 'المصدر (الصورة)']);
    expect(merged.length, 1 + 498 * 2);
    final row = merged.firstWhere((r) => r[3] == 'صورة 3.jpg');
    expect(row.sublist(0, 3), ['1006', 'شخص 6', 'عريف'], reason: 'الأعمدة المعكوسة تتوحد');

    // يشتغل كمرجع بالمدقق مباشرة
    final ref = TableFile(name: 'صور', kind: SourceKind.image, bytes: Uint8List(0), sheets: [TableSheet(name: 'الصور', rows: merged, index: 0)]);
    final target = TableFile(name: 't.csv', kind: SourceKind.csv, bytes: Uint8List(0), sheets: [
      TableSheet(name: 't', index: 0, rows: [
        ['رقم احصائي', 'الاسم', 'الرتبة'],
        ['1006', 'شخص 6', 'نقيب'],
        ['1007', 'شخص 7', 'نقيب'],
      ]),
    ]);
    final rep = runCheck([ref], [target], options: const CheckOptions(keyFields: ['stat'])).sheets.single;
    expect(rep.rows.map((r) => r.status), [RowStatus.diff, RowStatus.match]);
    expect(rep.rows.first.diffs.single.reference, 'عريف');
    expect(rep.rows.first.refRecord!.source, endsWith('صورة 3.jpg'), reason: 'يبين من يا صورة');
    dir.deleteSync(recursive: true);
  });
}
