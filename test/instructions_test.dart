import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/checker/checker.dart';
import 'package:nexa/core/checker/instructions.dart';
import 'package:nexa/core/tables/table_source.dart';

Uint8List fx(String n) => File('test/fixtures/$n').readAsBytesSync();
TableFile load(String n) => loadTableFile(n, fx(n));

void main() {
  test('تعليمات المستخدم: اترك الأسماء، صحح الرتب بس', () {
    final target = load('target.xlsx');
    final report = runCheck([load('ref.xlsx')], [target]);
    final all = buildCorrections(report)[target]!;
    expect(all.any((e) => e.col == 1), isTrue, reason: 'بدون تعليمات الأسماء تتصحح');
    final ins = CheckInstructions.fromJson({
      'rules': [
        {'action': 'skip', 'fields': ['name'], 'explain': 'لا تغيّر الأسماء'},
      ],
    }, {'name', 'rank', 'stat'});
    final edits = buildCorrections(report, allow: ins.allow)[target]!;
    expect(edits.any((e) => e.col == 1), isFalse);
    expect(edits.any((e) => e.value == 'ملازم'), isTrue, reason: 'الرتبة تبقى تتصحح');
  });

  test('آخر قاعدة تقرر، والشرط على قيمة بالصف', () {
    final target = load('target.xlsx');
    final report = runCheck([load('ref.xlsx')], [target]);
    final ins = CheckInstructions.fromJson({
      'rules': [
        {'action': 'skip'},
        {
          'action': 'apply',
          'if': {'source': 'ref', 'field': 'rank', 'op': 'eq', 'value': 'ملازم'},
        },
      ],
    }, {'name', 'rank', 'stat'});
    final edits = buildCorrections(report, allow: ins.allow)[target] ?? [];
    expect(edits, isNotEmpty);
    for (final e in edits) {
      expect(report.sheets.first.rows.firstWhere((r) => r.row == e.row).refRecord!.values['rank'], 'ملازم');
    }
  });

  test('اللقب: الاسم بالملف أطول من المرجع', () {
    final rule = CheckRule(skip: true, fields: {'name'}, diff: 'fileLonger');
    final d = CellDiff(col: 1, field: 'name', label: 'الاسم', target: 'علي حسين محمد الربيعي', reference: 'علي حسين محمد');
    final s = runCheck([load('ref.xlsx')], [load('target.xlsx')]).sheets.first;
    expect(rule.matches(s, s.rows.first, d), isTrue);
    final d2 = CellDiff(col: 1, field: 'name', label: 'الاسم', target: 'علي حسن محمد', reference: 'علي حسين محمد');
    expect(rule.matches(s, s.rows.first, d2), isFalse);
  });
}
