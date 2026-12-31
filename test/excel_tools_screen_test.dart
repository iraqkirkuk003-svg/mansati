import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/excel/excel_ops.dart' show AggFn;
import 'package:nexa/features/excel_tools/excel_new_screen.dart';
import 'package:nexa/features/excel_tools/excel_tools_screen.dart';

void main() {
  testWidgets('قسم إكسل: كل الأدوات بمجموعاتها مع شرح لكل أداة', (t) async {
    t.view.physicalSize = const Size(1300, 5700);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(const MaterialApp(home: Directionality(textDirection: TextDirection.rtl, child: ExcelToolsScreen())));
    await t.pump();
    expect(t.takeException(), isNull);
    final all = [for (final (_, tools) in excelToolGroups) ...tools];
    expect(all.length, 22);
    expect(excelToolGroups.length, 6);
    expect(all.map((x) => x.id).toSet().length, all.length);
    for (final x in all) {
      expect(find.byKey(Key('exceltool_${x.id}')), findsOneWidget, reason: x.title);
      expect(find.text(x.help), findsOneWidget, reason: 'شرح «${x.title}»');
    }
  });

  testWidgets('قسم إكسل على شاشة هاتف بلا تجاوز', (t) async {
    t.view.physicalSize = const Size(360, 780);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(const MaterialApp(home: Directionality(textDirection: TextDirection.rtl, child: ExcelToolsScreen())));
    await t.pump();
    for (var i = 0; i < 12; i++) {
      await t.drag(find.byType(Scrollable).first, const Offset(0, -500));
      await t.pump();
    }
    expect(t.takeException(), isNull);
  });

  testWidgets('جدول جديد: صف وعمود وتراجع', (t) async {
    await t.pumpWidget(const MaterialApp(home: Directionality(textDirection: TextDirection.rtl, child: ExcelNewScreen())));
    expect(find.byKey(const Key('xcell_5_3')), findsOneWidget);
    expect(find.byKey(const Key('xcell_6_0')), findsNothing);
    await t.tap(find.byKey(const Key('xnew_row_add')));
    await t.pump();
    expect(find.byKey(const Key('xcell_6_0')), findsOneWidget);
    await t.tap(find.byKey(const Key('xnew_col_add')));
    await t.pump();
    expect(find.byKey(const Key('xcell_0_4')), findsOneWidget);
    await t.tap(find.byKey(const Key('xnew_undo')));
    await t.pump();
    expect(find.byKey(const Key('xcell_0_4')), findsNothing);
    expect(find.byKey(const Key('xcell_6_0')), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  test('صفوف الجدول الجديد: الفارغ في الآخر يُترك والإجمالي معادلة للأعمدة الرقمية', () {
    expect(composeGridRows(const [['', ''], ['', '']], AggFn.sum), isNull);
    final (rows, bold) = composeGridRows(const [
      ['الاسم', 'العدد', 'السعر'],
      ['أحمد', '٣', '250'],
      ['سارة', '2', '100'],
      ['', '', ''],
    ], AggFn.sum)!;
    expect(rows.length, 4);
    expect(rows.last, ['المجموع', '=SUM(B2:B3)', '=SUM(C2:C3)']);
    expect(bold, contains(3));
  });
}
