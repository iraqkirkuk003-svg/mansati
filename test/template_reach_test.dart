import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/archive_excel.dart';
import 'package:nexa/core/archive/archive_store.dart';

/// نموذج ترحيل جديد: ينطبق على كل السنين، سنة وحدة، أو السنين الجاية بس (الموجودة تبقى على نموذجها).
/// وصنف جديد «للسنين الجاية» ما ينضاف للسنين الموجودة. وتعديل السنة يمشّي نموذجها الخاص وياها. بيانات وهمية.
void main() {
  test('وين ينطبق النموذج الجديد', () async {
    final s = await ArchiveStore.open(Directory.systemTemp.createTempSync('reach'));
    ArchiveFolder fold(int year) {
      final y = s.years.where((x) => x.year == year).firstOrNull ?? s.addYear(year);
      return s.addFolder(s.addSection(y.id, 'قسم $year').id, 'اضبارة $year', '1/$year');
    }

    final f25 = fold(2025), f26 = fold(2026);
    final bytes = defaultTemplate();
    final map = defaultTemplateMap('');
    String tpl(ArchiveFolder f, [String g = 'ج']) => templateFor(s, f, g).file;

    var changed = await attachGradeTemplateFor(s, 'ج', 'أ.xlsx', bytes, map);
    expect(changed.length, 2, reason: 'كل السنين: كل السجلات');
    final a = tpl(f25);
    expect(tpl(f26), a);

    changed = await attachGradeTemplateFor(s, 'ج', 'ب.xlsx', bytes, map, reach: TemplateReach.nextYears);
    expect(changed, isEmpty, reason: 'السنين الجاية بس: ولا سجل موجود يتغير');
    final b = gradeTemplates(s)['ج']!.file;
    expect(b, isNot(a));
    expect([tpl(f25), tpl(f26)], [a, a], reason: 'الموجودة على نموذجها');
    expect(File('${s.root.path}${Platform.pathSeparator}$a').existsSync(), isTrue, reason: 'ملف النموذج القديم ما انمسح');
    final f27 = fold(2027);
    expect(tpl(f27), b, reason: 'السنة الجديدة على الجديد');

    changed = await attachGradeTemplateFor(s, 'ج', 'ج.xlsx', bytes, map, reach: TemplateReach.oneYear, year: 2026);
    expect(changed, [f26]);
    final c = tpl(f26);
    expect([tpl(f25), tpl(f27)], [a, b]);
    expect(c, isNot(anyOf(a, b)));

    // صنف جديد للسنين الجاية بس
    await attachGradeTemplateFor(s, 'ب', 'صنف ب.xlsx', bytes, map, reach: TemplateReach.nextYears);
    expect(s.gradesOf(f25).contains('ب'), isFalse);
    expect(s.gradesOf(f27).contains('ب'), isFalse);
    final f28 = fold(2028);
    expect(s.gradesOf(f28).contains('ب'), isTrue);
    expect(tpl(f28, 'ب'), isNotEmpty);

    // تعديل السنة: نموذجها الخاص يمشي وياها
    await s.renameYear(s.years.firstWhere((y) => y.year == 2026), 2024);
    expect(tpl(f26), c);
    // كل السنين: الخاص يروح
    await attachGradeTemplateFor(s, 'ج', 'د.xlsx', bytes, map);
    final d = tpl(f25);
    expect([tpl(f26), tpl(f27), tpl(f28)], [d, d, d]);
    // ينحفظ
    await s.save();
    final again = await ArchiveStore.open(s.root);
    final g25 = again.folders.firstWhere((f) => f.id == f25.id), g28 = again.folders.firstWhere((f) => f.id == f28.id);
    expect(templateFor(again, g25, 'ج').file, d);
    expect(again.gradesOf(g25).contains('ب'), isFalse);
    expect(again.gradesOf(g28).contains('ب'), isTrue);
  });
}
