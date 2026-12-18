// مراجعة المدقق الذكي: حالات صعبة مصنوعة ببرامج خارجية (ci/make_checker_review_fixtures.py)
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/checker/checker.dart';
import 'package:nexa/core/normalize.dart';
import 'package:nexa/core/tables/table_source.dart';
import 'package:nexa/core/tables/table_writer.dart';

TableFile load(String name) => loadTableFile(name, File('test/fixtures/$name').readAsBytesSync());

void main() {
  final out = Directory('build/test_out')..createSync(recursive: true);
  final exp = jsonDecode(File('test/fixtures/review_expected.json').readAsStringSync()) as Map<String, dynamic>;

  test('القيم: الأرقام بالقيمة، والعشري مو نفس الصحيح', () {
    expect(sameValue('1.5', '15'), isFalse);
    expect(sameValue('12.000', '12000'), isFalse);
    expect(sameValue('1,250,000', '1250000'), isTrue);
    expect(sameValue('١٢٥٠٠٠٠', '1250000'), isTrue);
    expect(sameValue('07801234567', '7801234567'), isTrue);
    expect(sameValue('1001', '1001.0'), isTrue);
    expect(sameValue('123-45', '12345'), isTrue, reason: 'رقم مكتوب بشرطة');
    expect(sameValue('1/5/1990', '15/1990'), isFalse);
    expect(sameValue('حمزة', 'حمزه'), isTrue);
    expect(numberValue('٣٫٥'), 3.5);
    expect(numberValue('عريف'), isNull);
  });

  test('أسماء الأعمدة: اسم الأب واللقب مو "الاسم"', () {
    expect(canonicalField('اسم الأب'), startsWith('h:'));
    expect(canonicalField('اسم الجد'), startsWith('h:'));
    expect(canonicalField('اللقب'), startsWith('h:'));
    expect(canonicalField('صافي الراتب'), startsWith('h:'));
    expect(canonicalField('الاستقطاعات'), startsWith('h:'));
    expect(canonicalField('الراتب الاسمي'), 'salary');
    expect(canonicalField('اسم الأم'), 'mother');
    expect(canonicalField('الاسم الرباعي'), 'name');
  });

  for (final kind in ['xlsx', 'docx']) {
    test('المدقق: حالات صعبة ($kind)', () {
      final e = exp[kind] as Map<String, dynamic>;
      final ref = load('review_ref.xlsx');
      final tname = kind == 'xlsx' ? 'review_target.xlsx' : 'review_target_merged.docx';
      final target = load(tname);
      final report = runCheck([ref], [target]);
      final s = report.sheets.firstWhere((s) => s.rows.isNotEmpty);
      expect(s.keyField, 'stat');
      final want = (e['rows'] as Map).cast<String, List>();
      final got = {for (final r in s.rows) '${r.row}': r};
      expect(got.keys.toSet(), want.keys.toSet(),
          reason: 'الصفوف المفحوصة (المجموع والعناوين المتكررة ما تنحسب): ${got.keys}');
      for (final w in want.entries) {
        final r = got[w.key]!;
        final why = 'صف ${w.key} (${r.key}) ${r.note}: ${r.diffs.map((d) => '${d.field}:${d.target}→${d.reference}').join(' | ')}';
        expect(r.status.name, w.value[0], reason: why);
        expect(r.diffs.where((d) => !d.spellingOnly).map((d) => d.field).toSet(), (w.value[1] as List).cast<String>().toSet(), reason: why);
      }
      if (kind == 'xlsx') {
        expect(report.refNotFound.map((r) => r.values['stat']).toList(), (e['not_found'] as List).cast<String>(),
            reason: 'العناوين المتكررة بالمرجع ما تصير شخص');
        expect(got['3']!.note, contains('فارغ'));
        expect(got['5']!.note, contains('مكرر في هذا الملف'));
        expect(got['6']!.note, contains('مكرر في هذا الملف'));
      }

      // التصحيح (بدون الحالات المتعارضة) وإعادة القراءة
      final edits = buildCorrections(report)[target]!;
      final bytes = applyEdits(target, edits);
      final outName = kind == 'xlsx' ? 'review_fixed.xlsx' : 'review_fixed.docx';
      File('${out.path}/$outName').writeAsBytesSync(bytes);
      final back = loadTableFile(outName, bytes).sheets.first.rows;
      for (final f in (e['fixed'] as Map).cast<String, String>().entries) {
        final rc = f.key.split(',').map(int.parse).toList();
        expect(back[rc[0]][rc[1]], f.value, reason: 'الخلية ${f.key}');
      }
      // الصفوف المتعارضة ما تنمس
      if (kind == 'xlsx') {
        expect(back[3][1], '', reason: 'الرقم الفارغ ما يتعبى تلقائياً');
        expect(back[6][5], 'بغداد', reason: 'المكرر ما يتصحح تلقائياً');
      }
      // التدقيق من جديد على الملف المصحح: ما يبقى فرق حقيقي إلا بالحالات المتعارضة
      final again = runCheck([ref], [loadTableFile(outName, bytes)]);
      for (final r in again.sheets.firstWhere((s) => s.rows.isNotEmpty).rows) {
        if (r.status == RowStatus.conflict) continue;
        expect(r.status, RowStatus.match, reason: 'بعد التصحيح صف ${r.row} (${r.key}): ${r.diffs.map((d) => '${d.field}:${d.target}→${d.reference}').join(' | ')}');
      }
    });
  }

  test('الملف أكمل من المرجع (اسم الأم ثلاثي مقابل ثنائي): ما يتقصّر إلا إذا اخترت', () {
    TableFile csv(String name, String text) => loadTableFile(name, Uint8List.fromList(utf8.encode(text)));
    final ref = csv('ref.csv', 'الرقم الاحصائي,الاسم الكامل,اسم الام\n1,علي حسين كاظم,امينه محمد\n2,زيد علي جواد,صبيحه عبيد\n');
    final t = csv('t.csv', 'الرقم الاحصائي,الاسم الكامل,اسم الام\n1,علي حسين كاظم العزاوي,امينة محمد عبود\n2,زيد علي,صبيحة عبد عباس\n');
    final rep = runCheck([ref], [t]);
    final rows = rep.sheets.single.rows;
    final r1 = rows.firstWhere((r) => r.key == '1');
    expect(r1.status, RowStatus.match, reason: 'الملف أكمل بس');
    expect(r1.diffs.map((d) => d.fileMore).toSet(), {true});
    final r2 = rows.firstWhere((r) => r.key == '2');
    expect(r2.status, RowStatus.diff);
    expect(r2.diffs.firstWhere((d) => d.field == 'name').fileMore, isFalse, reason: 'المرجع أكمل: يتصحح');
    expect(r2.diffs.firstWhere((d) => d.field == 'mother').fileMore, isFalse, reason: 'عبد ≠ عبيد');
    expect(rep.sheets.single.rows.length, 2);
    final def = buildCorrections(rep)[t]!;
    expect(def.map((e) => '${e.row},${e.col}').toSet(), {'2,1', '2,2'});
    final all = buildCorrections(rep, includeFileMore: true)[t]!;
    expect(all.length, 4);
  });

  test('الملف أطول وبيه فرق حرف: نصحح الكلمات المشتركة ونبقي الزيادة؛ والمسافات مو فرق', () {
    TableFile csv(String name, String text) => loadTableFile(name, Uint8List.fromList(utf8.encode(text)));
    final ref = csv('ref.csv', 'الرقم الاحصائي,الاسم الكامل,اسم الام\n1,علي حسين كاظم,حنان محمود\n2,زيد علي  جواد,نجيبه ثجيل\n');
    final t = csv('t.csv', 'الرقم الاحصائي,الاسم الكامل,اسم الام\n1,علي حسين كاظم,جنان محمود كريم\n2,زيد علي جواد,نجيه  ثجيل سهر\n');
    final rep = runCheck([ref], [t]);
    final rows = rep.sheets.single.rows;
    final m1 = rows.firstWhere((r) => r.key == '1').diffs.single;
    expect(m1.field, 'mother');
    expect(m1.reference, 'حنان محمود كريم');
    expect(m1.spellingOnly || m1.fileMore, isFalse);
    final r2 = rows.firstWhere((r) => r.key == '2');
    expect(r2.diffs.where((d) => d.field == 'name'), isEmpty, reason: 'مسافتين = وحدة');
    expect(r2.diffs.single.reference, 'نجيبه ثجيل سهر');
  });

  test('حياة عبد (المرجع) ← حياة عبد وطبان (الملف): الملف أكمل', () {
    TableFile csv(String name, String text) => loadTableFile(name, Uint8List.fromList(utf8.encode(text)));
    final ref = csv('ref.csv', 'الرقم الاحصائي,اسم الام\n1,حياة عبد\n');
    final t = csv('t.csv', 'الرقم الاحصائي,اسم الام\n1,حياة  عبد وطبان\n');
    final d = runCheck([ref], [t]).sheets.single.rows.single.diffs.single;
    expect(d.fileMore, isTrue);
  });
}
