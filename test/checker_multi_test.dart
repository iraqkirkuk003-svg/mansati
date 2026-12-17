// مثال المستخدم: مرجع مقسوم على ملفين + ثلاث ملفات، كل ملف يتصحح بحقوله (ci/make_checker_multi_fixtures.py)
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/checker/checker.dart';
import 'package:nexa/core/normalize.dart';
import 'package:nexa/core/tables/table_source.dart';
import 'package:nexa/core/tables/table_writer.dart';

TableFile load(String name) => loadTableFile(name, File('test/fixtures/$name').readAsBytesSync());

void main() {
  final out = Directory('build/test_out')..createSync(recursive: true);
  final exp = jsonDecode(File('test/fixtures/multi_expected.json').readAsStringSync()) as Map<String, dynamic>;

  test('قراءة الأعمدة: المنصب المدموج، تاريخه مرتين، الموقع الجغرافي', () {
    final r1 = load('multi_ref1.xlsx').sheets.first.frame;
    expect(r1.groups.keys, contains('h:المنصب'));
    expect(r1.fields, containsAll(['h:المنصب#1', 'h:المنصب#2', 'h:تاريخالامرالاداري', 'h:تاريخكتابالنقل', 'rank', 'stat', 'name', 'gov', 'class', 'cert']));
    expect(r1.labels, containsAll(['تاريخ الامر الاداري', 'تاريخ كتاب النقل', 'المنصب (1)', 'المنصب (2)']));
    final r2 = load('multi_ref2.xlsx').sheets.first.frame;
    expect(r2.fields, containsAll(['h:بيرسن', 'birth', 'mother', 'h:المنصب#1', 'h:المنصب#2']));
    final m = load('multi_mawqi.xlsx').sheets.first.frame;
    expect(m.headerRow, 1);
    expect(m.fields[m.headers.indexOf('الموقع الجغرافي حسب المحافظة')], 'address', reason: 'مو المحافظة');
    expect(m.fields[m.headers.indexOf('محافظة السكن')], 'gov');
    final j = load('multi_jard.xlsx').sheets.first.frame;
    expect(j.headerRow, 1);
    expect(j.fields, containsAll(['h:المنصب', 'h:تاريخالامرالاداري', 'h:تاريخكتابالنقل', 'rank_est', 'rank', 'address']));
  });

  test('المرجع المقسوم على ملفين: كل شخص سجل واحد بكل حقوله', () {
    final recs = mergeAcrossSheets(collectReference([load('multi_ref1.xlsx'), load('multi_ref2.xlsx')]));
    expect(recs.length, 6);
    final p2 = recs.firstWhere((r) => r.values['stat'] == '1002');
    expect(p2.values['h:بيرسن'], '1125269');
    expect(p2.values['h:تاريخالامرالاداري'], '2008/07/03');
    expect(p2.values['h:المنصب'], 'مقر/ف مش2', reason: 'المنصب الفارغ + المكان');
    final p1 = recs.firstWhere((r) => r.values['stat'] == '1001');
    expect(p1.values['h:المنصب'], 'عنصر بندقيات حضيرة بندقية3/فصيل بنادق3/ف مش2');
  });

  test('كل ملف يتصحح بحقوله بس، والباقي ما ينمس', () {
    final refs = [load('multi_ref1.xlsx'), load('multi_ref2.xlsx')];
    final names = ['multi_jard.xlsx', 'multi_mawqi.xlsx', 'multi_wajbat.xlsx'];
    final targets = [for (final n in names) load(n)];
    final report = runCheck(refs, targets,
        options: CheckOptions(
          keyFields: const ['stat'],
          fileFields: {for (final n in names) n: (exp[n]['fields'] as List).cast<String>().toSet()},
        ));
    expect(report.refNotFound.map((r) => r.values['stat']).toList(), (exp['not_found'] as List).cast<String>());
    // الشخص الي رقمه غلط واسمه الكامل مطابق: ينلگى ويتصحح رقمه بالوجبات بس
    final keyFix = [for (final s in report.sheets) for (final r in s.rows) if (r.keyFix) '${s.file.name}:${r.row}'];
    expect(keyFix, containsAll(['multi_jard.xlsx:5', 'multi_wajbat.xlsx:3']));

    final edits = buildCorrections(report);
    for (var i = 0; i < names.length; i++) {
      final t = targets[i];
      final e = exp[names[i]] as Map<String, dynamic>;
      final bytes = applyEdits(t, edits[t] ?? const []);
      File('${out.path}/fixed_${names[i]}').writeAsBytesSync(bytes);
      final back = loadTableFile(names[i], bytes).sheets;
      String cell(String k) {
        final sheet = k.contains('|') ? int.parse(k.split('|').first) : 0;
        final rc = k.split('|').last.split(',').map(int.parse).toList();
        final rows = back[sheet].rows;
        return rc[0] < rows.length && rc[1] < rows[rc[0]].length ? rows[rc[0]][rc[1]] : '';
      }
      final fixed = (e['fixed'] as Map).cast<String, String>();
      for (final f in fixed.entries) {
        expect(cell(f.key), f.value, reason: '${names[i]} ${f.key}');
      }
      for (final f in (e['same'] as Map).cast<String, String>().entries) {
        expect(cell(f.key), f.value, reason: '${names[i]} ${f.key} لازم ما ينمس');
      }
      // ولا خلية ثانية تغيّرت غير المتوقعة
      final orig = t.sheets;
      final changed = <String>[];
      for (var si = 0; si < orig.length; si++) {
        for (var r = 0; r < orig[si].rows.length; r++) {
          for (var c = 0; c < orig[si].rows[r].length; c++) {
            final b = r < back[si].rows.length && c < back[si].rows[r].length ? back[si].rows[r][c] : '';
            if (normalizeText(b) != normalizeText(orig[si].rows[r][c])) changed.add(si == 0 ? '$r,$c' : '$si|$r,$c');
          }
        }
      }
      expect(changed.toSet(), fixed.keys.map((k) => k.startsWith('0|') ? k.substring(2) : k).toSet(),
          reason: '${names[i]}: الخلايا الي تغيّرت');
    }
  });

  test('ربط جدول بجدول: جدول مربوط بورقة ما بيها الشخص يطلعه "غير موجود"', () {
    final refs = [load('multi_ref1.xlsx')];
    final t = load('multi_wajbat.xlsx');
    final s0 = t.sheets.expand(sheetBlocks).first;
    final report = runCheck(refs, [t],
        options: CheckOptions(keyFields: const ['stat'], sheetPairs: {sheetId(t, s0): {'غير موجود#0@0'}}));
    final first = report.sheets.firstWhere((s) => sheetId(s.file, s.sheet) == sheetId(t, s0));
    expect(first.rows.every((r) => r.status == RowStatus.missing || r.keyFix == false), isTrue);
    expect(first.count(RowStatus.match) + first.count(RowStatus.diff), 0);
  });
}
