import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/excel/excel_ops.dart';
import 'package:nexa/core/excel/xlsx_edit.dart';
import 'package:nexa/core/excel/xlsx_pkg.dart';
import 'package:nexa/core/excel/xlsx_styles.dart';
import 'package:nexa/core/tables/xlsx_builder.dart' show buildXlsx;
import 'package:nexa/features/excel_editor/excel_editor_screen.dart';

/// محرر إكسل: التنسيقات والإدراج والتصفية وتمييز المكرر على ملف حقيقي، والنواتج تُفحص بـ openpyxl (expected.json).
void main() {
  final out = Directory('build/test_out/excel_editor')..createSync(recursive: true);
  final expected = <String, Object>{};
  void save(String n, Uint8List b, Map<String, Object> e) {
    File('${out.path}/$n.xlsx').writeAsBytesSync(b);
    expected['$n.xlsx'] = e;
  }

  tearDownAll(() => File('${out.path}/expected.json').writeAsStringSync(const JsonEncoder.withIndent(' ').convert(expected)));
  final src = File('test/fixtures/excel_ops.xlsx').readAsBytesSync();

  test('التنسيق: خط وحجم ولون وتعبئة وحدود ومحاذاة وتنسيق رقم، ويُقرأ كما كُتب', () {
    final pkg = XlsxPkg(src);
    final st = XStyles(pkg);
    final s = pkg.sheet(0);
    final c = s.cell(2, 2)!;
    c.style = st.restyle(c.style ?? 0, bold: true, italic: true, font: 'Tahoma', size: 14, color: 'C00000', fill: 'FFFF00', border: 'all', hAlign: 'center', numFmt: '#,##0.00');
    final l = st.look(c.style!);
    expect((l.bold, l.italic, l.font, l.size, l.color, l.fill, l.border, l.hAlign, l.numFmt), (true, true, 'Tahoma', 14.0, 'C00000', 'FFFF00', true, 'center', '#,##0.00'));
    // نفس الطلب مرة ثانية لا يضيف تنسيقاً جديداً
    expect(st.restyle(c.style!, bold: true), c.style);
    s.write();
    final b = pkg.save();
    save('styled', b, {
      'cells': [
        {'sheet': 'الموظفين', 'ref': 'C3', 'bold': true, 'italic': true, 'font': 'Tahoma', 'size': 14, 'color': 'C00000', 'fill': 'FFFF00', 'halign': 'center', 'numfmt': '#,##0.00'},
      ],
    });
    expect(formatValue('1234.5', '#,##0.00'), '1,234.50');
    expect(formatValue('0.256', '0%'), '26%');
    expect(formatValue('45000', 'yyyy/mm/dd'), '2023/03/15');
    expect(formatValue('1500000', '#,##0 "د.ع"'), '1,500,000 د.ع');
  });

  test('إدراج صف وعمود: المعادلات والدمج تتزحزح', () {
    final pkg = XlsxPkg(src);
    final s = pkg.sheet(0);
    insertRows(s, 3, 1);
    expect(s.cell(10, 2)!.formula, 'SUM(C3:C10)', reason: 'الإجمالي ينزل والنطاق يتمدد');
    expect(s.cell(4, 4)!.formula, 'C5+D5');
    insertCols(s, 1, 1);
    expect(s.cell(10, 3)!.formula, 'SUM(D3:D10)');
    expect(s.merges, ['A1:H1']);
    expect(s.text(1, 2), 'القسم');
    s.write();
    save('inserted', pkg.save(), {
      'values': [
        {'sheet': 'الموظفين', 'ref': 'D11', 'formula': '=SUM(D3:D10)'},
        {'sheet': 'الموظفين', 'ref': 'C2', 'value': 'القسم'},
      ],
    });
  });

  test('التصفية: الصفوف غير المطابقة تُخفى ويُكتب autoFilter، والإلغاء يُظهرها', () {
    final pkg = XlsxPkg(src);
    final s = pkg.sheet(0);
    final n = applyFilter(s, 1, 8, 0, 6, 1, {'المالية'});
    expect(n, 4, reason: 'سارة وزينب ومحمد والصف الفارغ');
    expect(rowHidden(s, 3), isTrue);
    expect(rowHidden(s, 2), isFalse);
    s.write();
    final b = pkg.save();
    save('filtered', b, {'hidden': [4, 5, 8, 9], 'autofilter': 'A2:G9'});
    final again = XlsxPkg(b).sheet(0);
    expect(rowHidden(again, 3), isTrue);
    clearFilter(again);
    expect(rowHidden(again, 3), isFalse);
  });

  test('تمييز المكرر: تنسيق شرطي duplicateValues، والخلايا المكررة تُعرف', () {
    final pkg = XlsxPkg(src);
    final st = XStyles(pkg);
    final s = pkg.sheet(0);
    final n = highlightDuplicates(s, st, 'A3:A9');
    expect(n, 2, reason: 'أحمد علي مرتين');
    expect(duplicateCells(s), {(2, 0), (6, 0)});
    s.write();
    final b = pkg.save();
    save('duplicates', b, {'cf': 'A3:A9'});
    clearDuplicateRules(s);
    expect(duplicateCells(s), isEmpty);
  });

  testWidgets('شاشة المحرر: كتابة قيمة ومعادلة، عريض وتظليل، فرز، تمييز المكرر، تراجع', (t) async {
    t.view.physicalSize = const Size(1200, 1400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(home: ExcelEditorScreen(bytes: ensureXlsx(src), name: 'كشف.xlsx')));
    await t.pump();
    expect(t.takeException(), isNull);
    final s = t.state<ExcelEditorScreenState>(find.byType(ExcelEditorScreen));
    // خلية C3 ← 950
    await t.tapAt(s.grid.cellCenter(2, 2));
    await t.pump();
    expect(find.text('C3'), findsWidgets);
    await t.enterText(find.byKey(const Key('xed_formula')), '950');
    await t.tap(find.byKey(const Key('xed_enter')));
    await t.pump();
    expect(s.sheet.text(2, 2), '950');
    expect(s.sheet.cell(9, 2)!.text, '6350', reason: 'الإجمالي يتحدث');
    // معادلة في H3
    await t.tapAt(s.grid.cellCenter(2, 7));
    await t.pump();
    await t.enterText(find.byKey(const Key('xed_formula')), '=C3*2');
    await t.tap(find.byKey(const Key('xed_enter')));
    await t.pump();
    expect(s.sheet.cell(2, 7)!.formula, 'C3*2');
    expect(s.sheet.cell(2, 7)!.text, '1900');
    // عريض
    await t.tapAt(s.grid.cellCenter(2, 2));
    await t.pump();
    await t.tap(find.byKey(const Key('xed_bold')));
    await t.pump();
    expect(s.look(s.sheet.cell(2, 2)!.style).bold, isTrue);
    // تظليل
    await t.tap(find.byKey(const Key('xed_fill')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('xcolor_FFC000')));
    await t.pumpAndSettle();
    expect(s.look(s.sheet.cell(2, 2)!.style).fill, 'FFC000');
    // تمييز المكرر في عمود الاسم
    await t.tapAt(s.grid.cellCenter(2, 0));
    await t.pump();
    await t.tap(find.text('بيانات'));
    await t.pumpAndSettle();
    if (Scrollable.maybeOf(t.element(find.byKey(const Key('xed_dups')))) case final b?) await b.position.ensureVisible(t.renderObject(find.byKey(const Key('xed_dups'))), alignment: 0.5);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('xed_dups')));
    await t.pumpAndSettle();
    expect(duplicateCells(s.sheet), isNotEmpty);
    // تراجع عن التمييز
    s.undo();
    await t.pump();
    expect(duplicateCells(s.sheet), isEmpty);
    expect(t.takeException(), isNull);
  });

  test('تصفية عدة أعمدة معاً، وشروط الأرقام والنصوص، وتبقى بعد الحفظ', () {
    final p = XlsxPkg(buildXlsx([('كشف', [['القسم', 'العدد', 'الاسم'], ['المالية', '10', 'أحمد علي'], ['الإدارة', '25', 'علي حسن'], ['المالية', '40', 'سعد كريم'], ['المخازن', '7', ''], ['المالية', '٣٥', 'علي سعد']])]));
    final s = p.sheet(0);
    const area = (0, 5, 0, 2);
    List<int> shown(XSheet s) => [for (var r = 1; r <= 5; r++) if (!rowHidden(s, r)) r];
    expect(setFilter(s, area, 0, const ColFilter.values({'المالية'})), 2);
    expect(shown(s), [1, 3, 5]);
    setFilter(s, area, 1, const ColFilter.rules([('greaterThan', '20')]));
    expect(shown(s), [3, 5], reason: 'الشرطان معاً');
    setFilter(s, area, 2, const ColFilter.rules([('equal', '*علي*')]));
    expect(shown(s), [5]);
    s.write();
    final again = XlsxPkg(p.save()).sheet(0), f = filtersOf(again)!;
    expect(f.area, (0, 5, 0, 2));
    expect([f.cols.keys.toList(), f.cols[0]!.values, f.cols[1]!.rules, f.cols[2]!.rules], [[0, 1, 2], {'المالية'}, [('greaterThan', '20')], [('equal', '*علي*')]]);
    expect(shown(again), [5]);
    setFilter(again, area, 0, null);
    expect(shown(again), [2, 5], reason: 'إزالة شرط عمود تُبقي شروط غيره');
    setFilter(again, area, 1, const ColFilter.rules([('lessThan', '10'), ('greaterThanOrEqual', '40')], both: false));
    setFilter(again, area, 2, null);
    expect(shown(again), [3, 4]);
    setFilter(again, area, 2, const ColFilter.values({''}));
    expect(shown(again), [4], reason: 'الفارغ');
    clearFilter(again);
    expect(shown(again), [1, 2, 3, 4, 5]);
  });
}
