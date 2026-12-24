import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/checker/checker.dart';
import 'package:nexa/core/tables/table_source.dart';
import 'package:nexa/features/checker/checker_screen.dart';
import 'package:nexa/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// نتائج المدقق: الضغط على أي دائرة يطلّع أسماء الي بيها (والرقم والملف والصف)، والبحث يصفّيهم.
void main() {
  testWidgets('دوائر الحالة تعرض الأسماء', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final ref = loadTableFile('ref.xlsx', File('test/fixtures/ref.xlsx').readAsBytesSync());
    final target = loadTableFile('target.xlsx', File('test/fixtures/target.xlsx').readAsBytesSync());
    final rep = runCheck([ref], [target]);
    final byStatus = <RowStatus, int>{};
    for (final s in rep.sheets) {
      for (final r in s.rows) {
        byStatus[r.status] = (byStatus[r.status] ?? 0) + 1;
      }
    }
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(Brightness.dark),
      builder: (c, w) => Directionality(textDirection: TextDirection.rtl, child: w!),
      home: CheckResultsScreen(report: rep, refs: [ref]),
    ));
    await tester.pumpAndSettle();

    final list = find.byKey(const Key('checker_names_list'));
    for (final st in byStatus.keys) {
      await tester.tap(find.byKey(Key('checker_status_${st.name}')));
      await tester.pumpAndSettle();
      expect(list, findsOneWidget, reason: '${st.name}: القائمة ما طلعت');
      expect(find.descendant(of: list, matching: find.byType(ListTile)), findsNWidgets(byStatus[st]!), reason: st.name);
      // كل اسم بالحالة موجود بالقائمة
      for (final s in rep.sheets) {
        final nameCol = s.sheet.frame.col('name');
        for (final r in s.rows.where((r) => r.status == st)) {
          final name = s.sheet.rows[r.row][nameCol].trim();
          expect(find.descendant(of: list, matching: find.text(name)), findsOneWidget, reason: '${st.name}: $name');
        }
      }
      Navigator.of(tester.element(list)).pop();
      await tester.pumpAndSettle();
      // الضغطة الثانية تشيل التصفية (بدون ما تفتح القائمة)
      await tester.tap(find.byKey(Key('checker_status_${st.name}')));
      await tester.pumpAndSettle();
      expect(list, findsNothing);
    }

    // البحث برقم: «سعد ماجد» (غير موجود بالمرجع) بس
    final missing = byStatus[RowStatus.missing] ?? 0;
    expect(missing, greaterThan(0));
    await tester.tap(find.byKey(const Key('checker_status_missing')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('checker_names_search')), '199012345690');
    await tester.pumpAndSettle();
    expect(find.descendant(of: list, matching: find.byType(ListTile)), findsOneWidget);
    expect(find.descendant(of: list, matching: find.text('سعد ماجد')), findsOneWidget);
    Navigator.of(tester.element(list)).pop();
    await tester.pumpAndSettle();

    // «في المرجع فقط»: زيد خالد
    expect(rep.refNotFound, isNotEmpty);
    await tester.tap(find.byKey(const Key('checker_status_refonly')));
    await tester.pumpAndSettle();
    expect(find.descendant(of: list, matching: find.byType(ListTile)), findsNWidgets(rep.refNotFound.length));
    expect(find.descendant(of: list, matching: find.text('زيد خالد')), findsOneWidget);
  });
}
