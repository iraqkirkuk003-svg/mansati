import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/checker/checker.dart' show CellEdit;
import 'package:nexa/core/excel/excel_analyze.dart';
import 'package:nexa/core/excel/excel_build.dart';
import 'package:nexa/core/excel/excel_chart.dart';
import 'package:nexa/core/excel/excel_ops.dart';
import 'package:nexa/core/excel/formula_refs.dart';
import 'package:nexa/core/excel/xlsx_pkg.dart';
import 'package:nexa/core/ooxml/spreadsheet.dart';
import 'package:nexa/core/tables/table_writer.dart' show editXlsx;
import 'package:nexa/features/excel_tools/excel_tools_screen.dart' show batchStepsOp;
import 'package:xml/xml.dart';

/// أدوات إكسل على ملف بشكل ملفات إكسل الحقيقية (نصوص مشتركة، معادلة مشتركة، دمج، تنسيق شرطي، تحقق، صف إجمالي).
/// النواتج تُكتب في build/test_out/excel وتُفحص بعدها بـ openpyxl وليبر أوفيس (يعيد حساب المعادلات).
void main() {
  final out = Directory('build/test_out/excel')..createSync(recursive: true);
  final src = File('test/fixtures/excel_ops.xlsx').readAsBytesSync();
  void save(String n, Uint8List b) => File('${out.path}/$n.xlsx').writeAsBytesSync(b);

  XSheet sheet(Uint8List b, [int i = 0]) => XlsxPkg(b).sheet(i);

  /// كل رقم تنسيق في الأوراق موجود في styles.xml.
  void stylesValid(Uint8List b, String what) {
    final pkg = XlsxPkg(b);
    final n = pkg.xml(pkg.stylesPath)!.rootElement.childElements.firstWhere((e) => e.localName == 'cellXfs').childElements.length;
    for (var i = 0; i < pkg.sheets.length; i++) {
      final s = pkg.sheet(i);
      for (final r in s.rows.values) {
        for (final c in r.cells.values) {
          if (c.style != null) expect(c.style! < n, isTrue, reason: '$what: تنسيق ${c.style} من $n');
        }
      }
    }
  }

  group('المراجع في المعادلات', () {
    test('الإزاحة: النسبي يتحرك والمطلق يبقى، والنصوص وأسماء الدوال لا تُمس', () {
      expect(shiftFormula('C3+D3', 2, 0), 'C5+D5');
      expect(shiftFormula(r'$C$3+C3', 1, 0), r'$C$3+C4');
      expect(shiftFormula('SUM(A1:A3)*Sheet2!B2', 1, 1), 'SUM(B2:B4)*Sheet2!C3');
      expect(shiftFormula('"A1"&A1', 1, 0), '"A1"&A2');
      expect(shiftFormula('LOG10(A1)+ZZZ2023', 1, 0), 'LOG10(A2)+ZZZ2023', reason: 'ZZZ بعد آخر عمود (XFD) فهو اسم لا مرجع');
      expect(shiftFormula('A1', -1, 0), '#REF!');
    });

    test('حذف الصفوف: النطاق يتقلص والمرجع المحذوف يصير #REF!، وأوراق أخرى لا تتغير', () {
      final m = (int r) => r == 4 ? null : (r > 4 ? r - 1 : r);
      expect(remapRows('SUM(C3:C9)', m, 'S'), 'SUM(C3:C8)');
      expect(remapRows('C5*2', m, 'S'), '#REF!*2');
      expect(remapRows('C7+Other!C7', m, 'S'), 'C6+Other!C7');
      expect(remapRows("'الموظفين'!C7", m, 'الموظفين'), "'الموظفين'!C6");
      expect(remapSqref('A1:G1', (r) => r, (c) => c == 5 ? null : (c > 5 ? c - 1 : c)), 'A1:F1');
      expect((colLetters(0), colLetters(25), colLetters(26), colIndex('AB')), ('A', 'Z', 'AA', 27));
    });
  });

  test('قراءة الملف: النصوص المشتركة والمعادلة المشتركة والعناوين وصف الإجمالي', () {
    final s = sheet(src);
    expect(s.text(1, 0), 'الاسم');
    expect(headerRow(s), 1, reason: 'العنوان الكبير المدموج ليس صف العناوين');
    expect(s.cell(3, 4)!.formula, 'C4+D4', reason: 'المعادلة المشتركة تُفك لكل خلية');
    expect(s.cell(3, 4)!.text, '1350');
    expect(isTotalRow(s, 9), isTrue);
    expect(dataRows(s), [2, 3, 5, 6, 7, 8]);
  });

  test('إعادة حساب القيم المحفوظة للمعادلات (والبحث الذي لا يجد يعطي ‎#N/A مثل إكسل، والدالة المجهولة تبقى قيمتها)', () {
    final b = buildStyledXlsx([
      XBuildSheet('أ', const [
        ['أ', 'ب', 'ج'],
        ['2', '3', '=A2*B2+(A2-1)/2'],
        ['4', 'نص', '=SUM(A2:B3)'],
        ['', '', '=AVERAGE(A2,A3)+C2'],
        ['', '', '=VLOOKUP(1,A2:B3,2,0)'],
        ['', '', '=A3+B3'],
        ['', '', '=دالة_غريبة(1)'],
      ]),
    ]);
    final pkg = XlsxPkg(b);
    final s = pkg.sheet(0);
    s.cell(4, 2)!.text = '99';
    s.cell(6, 2)!.text = '99';
    refreshCachedValues(s);
    expect([for (var r = 1; r <= 5; r++) s.cell(r, 2)!.text], ['6.5', '9', '9.5', '#N/A', s.cell(5, 2)!.text]);
    expect(s.cell(6, 2)!.text, '99');
    expect(s.cell(5, 2)!.text, isNot('4'), reason: 'جمع رقم مع نص لا يُحسب');
  });

  test('حذف الفارغ: الصف والعمود الفارغان يُحذفان، والمعادلات والدمج والتنسيق الشرطي تتعدل', () {
    final (b, n) = onSheets(src, const [0], removeEmpty);
    save('remove_empty', b);
    stylesValid(b, 'empty');
    expect(n, 2);
    final s = sheet(b);
    expect(s.text(1, 5), 'ملاحظات', reason: 'العمود G صار F');
    expect(s.cell(8, 2)!.formula, 'SUM(C3:C8)');
    expect(s.cell(4, 4)!.formula, 'C5+D5');
    expect(s.merges, ['A1:F1']);
    final x = s.doc.toXmlString();
    expect(x, contains('sqref="C3:C8"'));
    expect(x, contains('sqref="B3:B8"'));
    final cols = s.doc.rootElement.descendants.whereType<XmlElement>().where((e) => e.localName == 'col').map((e) => '${e.getAttribute('min')}:${e.getAttribute('width')}').toList();
    expect(cols, ['1:18', '6:22']);
  });

  test('إزالة المكرر: الصف المطابق يُحذف ويبقى الأول، والإجمالي يتعدل', () {
    final (b, n) = onSheets(src, const [0], removeDuplicates);
    save('dedupe', b);
    expect(n, 1);
    final s = sheet(b);
    expect([for (final r in dataRows(s)) s.text(r, 0)].where((x) => x.isNotEmpty).toList(), ['أحمد علي', 'سارة حسن', 'علي كريم', 'زينب محمد', 'محمد جاسم']);
    expect(s.cell(8, 2)!.formula, 'SUM(C3:C8)');
    expect(s.cell(8, 2)!.text, '5400', reason: 'القيمة المحفوظة تُحسب من جديد بعد حذف المكرر (900)');
    final (_, byName) = onSheets(src, const [0], (x) => removeDuplicates(x, keys: const [1]));
    expect(byName, 3, reason: 'حسب القسم: يبقى أول موظف من كل قسم');
  });

  test('الفرز تنازلياً بالراتب: المعادلات تتبع صفوفها والإجمالي والعناوين بمكانها', () {
    final (b, n) = onSheets(src, const [0], (s) => sortRows(s, const [(2, false)]));
    save('sorted', b);
    expect(n, 6);
    final s = sheet(b);
    expect([for (final r in [2, 3, 5, 6, 7, 8]) s.text(r, 0)], ['زينب محمد', 'سارة حسن', 'محمد جاسم', 'أحمد علي', 'أحمد علي', 'علي كريم']);
    expect(s.cell(2, 4)!.formula, 'C3+D3');
    expect(s.cell(5, 4)!.formula, 'C6+D6');
    expect(s.text(1, 0), 'الاسم');
    expect(s.cell(9, 2)!.formula, 'SUM(C3:C9)');
    expect(s.merges, ['A1:G1']);
  });

  test('الاستخراج بشرط وأعمدة مختارة بتنسيقها', () {
    final (b, n) = extractRows(src, 0, const [RowCond(1, CondOp.equals, 'المالية')], columns: const [0, 2]);
    save('extract', b);
    stylesValid(b, 'extract');
    expect(n, 3);
    final pkg = XlsxPkg(b);
    expect(pkg.sheets.length, 1);
    final s = pkg.sheet(0);
    expect(s.text(1, 1), 'الراتب');
    expect([for (final r in dataRows(s)) s.text(r, 1)], ['900', '700', '900']);
    expect(s.maxCol, 1);
    expect(s.merges, ['A1:B1']);
    final (_, big) = extractRows(src, 0, const [RowCond(2, CondOp.greater, '١٠٠٠')]);
    expect(big, 3, reason: 'أكبر من ١٠٠٠ بالأرقام العربية: 1200 و1500 و1100');
  });

  test('التقسيم: كل ورقة في ملف، وورقة لكل قسم', () {
    final parts = splitSheets(src);
    expect(parts.map((p) => p.$1), ['الموظفين', 'الفرع الثاني']);
    for (final (n, b) in parts) {
      save('split_$n', b);
      expect(XlsxPkg(b).sheets.length, 1);
      expect(parseSpreadsheet(b).sheets.single.name, n);
    }
    final b = splitByColumn(src, 0, 1);
    save('split_by_dept', b);
    stylesValid(b, 'split');
    final pkg = XlsxPkg(b);
    expect(pkg.sheets.map((s) => s.name), ['المالية', 'الإدارة', 'الصيانة']);
    final fin = pkg.sheet(0);
    expect([for (final r in dataRows(fin)) fin.text(r, 0)], ['أحمد علي', 'علي كريم', 'أحمد علي']);
    expect(fin.text(0, 0), 'كشف رواتب تجريبي', reason: 'العنوان الكبير يبقى');
  });

  test('دمج الأوراق ودمج الملفات', () {
    final (b, n) = stackSheets(src, const [0, 1]);
    save('stacked', b);
    stylesValid(b, 'stack');
    expect(n, 8);
    final wb = parseSpreadsheet(b);
    final m = wb.sheets.last;
    expect(m.name, 'الدمج');
    expect(m.rows.first.take(4), ['المصدر', 'الاسم', 'القسم', 'الراتب']);
    expect(m.rows.last.take(3), ['الفرع الثاني', 'هدى سالم', 'الصيانة']);
    final other = File('test/fixtures/matrix_source.xlsx').readAsBytesSync();
    final (mb, sheets) = mergeWorkbooks([('أ', src), ('ب', other)]);
    save('merged_files', mb);
    stylesValid(mb, 'merge');
    expect(sheets, 2 + XlsxPkg(other).sheets.length);
    final names = parseSpreadsheet(mb).sheets.map((s) => s.name).toList();
    expect(names.take(2), ['الموظفين', 'الفرع الثاني']);
    final (sb, rows) = mergeWorkbooks([('أ', src), ('ج', src)], stack: true);
    save('merged_stack', sb);
    expect(rows, 16);
    expect(XlsxPkg(sb).sheets.length, 1);
  });

  test('المعادلات التلقائية بقيم محسوبة، ورفض صف إجمالي ثانٍ', () {
    final (b, n) = onSheets(src, const [1], (s) => addTotals(s, AggFn.sum, column: true));
    save('totals', b);
    expect(n, greaterThanOrEqualTo(4));
    final s = sheet(b, 1);
    expect(s.cell(3, 2)!.formula, 'SUM(C2:C3)');
    expect(s.cell(3, 2)!.text, '1750');
    expect(s.text(3, 0), 'المجموع');
    expect(s.cell(1, 4)!.formula, 'SUM(C2:D2)');
    expect(s.cell(1, 4)!.text, '860');
    expect(() => onSheets(src, const [0], (x) => addTotals(x, AggFn.sum)), throwsA(isA<FormatException>()));
    expect(XlsxPkg(b).workbook.toXmlString(), contains('fullCalcOnLoad="1"'));
  });

  test('التنسيق: عناوين عريضة، حدود، عرض الأعمدة، تثبيت، وتصفية', () {
    final (b, _) = onSheets(src, const [1], formatTable);
    save('formatted', b);
    stylesValid(b, 'format');
    final x = sheet(b, 1).doc.toXmlString();
    expect(x, contains('state="frozen"'));
    expect(x, contains('<autoFilter ref="A1:D3"'));
    expect(x, contains('customWidth="1"'));
    final st = XlsxPkg(b).xml(XlsxPkg(b).stylesPath)!.toXmlString();
    expect(st, contains('style="thin"'));
  });

  test('النص إلى أعمدة، ودمج الخلايا وفكها', () {
    final (b, n) = onSheets(src, const [0], (s) => textToColumns(s, 0, ' '));
    save('text_columns', b);
    expect(n, 2);
    final s = sheet(b);
    expect((s.text(1, 7), s.text(2, 7), s.text(2, 8)), ('الاسم 1', 'أحمد', 'علي'));
    final (u, k) = onSheets(src, const [0], (s) => unmergeAll(s, fill: true));
    expect(k, 1);
    expect(sheet(u).text(0, 3), 'كشف رواتب تجريبي');
    expect(sheet(u).merges, isEmpty);
    final (mr, _) = onSheets(src, const [1], (s) {
      mergeRange(s, 'A3:B3');
      return 1;
    });
    expect(sheet(mr, 1).merges, ['A3:B3']);
    expect(sheet(mr, 1).text(2, 1), '');
    final runs = buildStyledXlsx([
      XBuildSheet('أ', const [
        ['القسم', 'الاسم'],
        ['أ', '1'],
        ['أ', '2'],
        ['ب', '3'],
        ['ب', '4'],
        ['ب', '5'],
        ['ج', '6'],
      ]),
    ]);
    final (rb, rn) = onSheets(runs, const [0], (s) => mergeEqualRuns(s, 0));
    save('merge_runs', rb);
    expect(rn, 2);
    expect(sheet(rb).merges, ['A2:A3', 'A4:A6']);
  });

  test('رسم بياني: أجزاء الرسم والعلاقات وأنواع المحتوى', () {
    for (final k in ChartKind.values) {
      final b = addChart(src, 0, k, 0, const [2, 3], title: 'رواتب ${k.label}');
      save('chart_${k.name}', b);
      final pkg = XlsxPkg(b);
      expect(pkg.parts.keys.where((p) => p.startsWith('xl/charts/')).length, 1);
      expect(pkg.parts.keys.where((p) => p.startsWith('xl/drawings/drawing')).length, 1);
      final c = pkg.xml('xl/charts/chart1.xml')!.toXmlString();
      expect(c, contains("'الموظفين'!\$C\$3:\$C\$9"), reason: 'البيانات بدون صف الإجمالي');
      expect(pkg.sheet(0).doc.toXmlString(), contains('<drawing'));
      expect(pkg.xml('[Content_Types].xml')!.toXmlString(), contains('/xl/charts/chart1.xml'));
    }
    // رسم ثانٍ على الورقة نفسها يُضاف إلى الرسم الموجود
    final two = addChart(addChart(src, 1, ChartKind.column, 0, const [2]), 1, ChartKind.pie, 0, const [3]);
    save('chart_two', two);
    final pkg = XlsxPkg(two);
    expect(pkg.parts.keys.where((p) => p.startsWith('xl/charts/')).length, 2);
    expect(pkg.parts.keys.where((p) => RegExp(r'^xl/drawings/drawing\d+\.xml$').hasMatch(p)).length, 1);
  });

  test('التحليل والمقارنة', () {
    final st = tableStats(src);
    final sal = st.first.columns.firstWhere((c) => c.name == 'الراتب');
    expect(sal.sum, 6300, reason: 'بدون صف الإجمالي');
    expect(sal.max, 1500);
    final dept = st.first.columns.firstWhere((c) => c.name == 'القسم');
    expect(dept.top.first, ('المالية', 3));
    save('report', statsReportXlsx(st));
    expect(statsText(st), contains('المجموع 6300'));
    expect(st.first.rows, 6);
    final changed = editXlsx(src, [CellEdit(sheetIndex: 0, row: 2, col: 2, value: '950')], highlight: false);
    final cs = sheet(changed);
    expect((cs.text(2, 4), cs.text(9, 2)), ('1050', '6350'), reason: 'المعادلات المعتمدة على الخلية المعدّلة تتحدث قيمها');
    final c = compareWorkbooks(src, changed);
    // الخلية المعدّلة، ومعادلتا المجموع المعتمدتان عليها
    expect(c.diffs.map((d) => d.where).toList()..sort(), ['C10', 'C3', 'E3']);
    final d3 = c.diffs.firstWhere((d) => d.where == 'C3');
    expect((d3.a, d3.b), ('900', '950'));
    final (rep, marked) = compareReports(c, changed, 'أ', 'ب');
    save('compare_report', rep);
    save('compare_marked', marked);
    final byKey = compareWorkbooks(src, changed, keyCol: 0);
    expect(byKey.count(XDiffKind.changed), greaterThanOrEqualTo(1));
    expect(compareWorkbooks(src, src).diffs, isEmpty);
  });

  test('المعالجة الجماعية: الخطوات بالترتيب على الورقة', () {
    final (b, n) = onSheets(src, const [0], batchStepsOp(const ['format', 'empty', 'dupes']));
    save('batch', b);
    stylesValid(b, 'batch');
    expect(n, greaterThan(3));
    final s = sheet(b);
    expect(s.cell(7, 2)!.formula, 'SUM(C3:C7)');
    expect(s.cell(7, 2)!.text, '5400');
    expect(s.doc.toXmlString(), contains('state="frozen"'));
  });

  test('إنشاء جدول: الأرقام أرقام، والطويلة نص، والمعادلات معادلات', () {
    final b = buildStyledXlsx([
      XBuildSheet('أ', const [
        ['الاسم', 'الإحصائي', 'العدد', 'السعر', 'المبلغ'],
        ['أحمد', '811331171234', '٣', '250', '=C2*D2'],
        ['سارة', '0771234567', '2', '100', '=C3*D3'],
      ]),
    ]);
    save('built', b);
    final s = sheet(b);
    expect(s.cell(1, 2)!.kind, XKind.num, reason: 'الأرقام العربية تُكتب أرقاماً');
    expect(s.cell(1, 1)!.kind, XKind.str, reason: 'الرقم الطويل يبقى نصاً');
    expect(s.cell(2, 1)!.kind, XKind.str, reason: 'الرقم الذي يبدأ بصفر يبقى نصاً');
    expect(s.cell(1, 4)!.formula, 'C2*D2');
  });
}
