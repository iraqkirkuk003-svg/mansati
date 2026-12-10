import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mansati/core/ai/batch_ocr.dart';
import 'package:mansati/core/ai/groq_client.dart';
import 'package:mansati/core/checker/checker.dart';
import 'package:mansati/core/tables/table_source.dart';

void main() {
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
