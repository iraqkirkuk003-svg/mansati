import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/excel/formula_engine.dart';
import 'package:nexa/core/excel/number_format.dart';
import 'package:nexa/core/excel/workbook_calc.dart';
import 'package:nexa/core/excel/xlsx_pkg.dart';
import 'package:nexa/core/excel/excel_build.dart';

/// محرك المعادلات مقابل برنامج مستقل: القيم المحفوظة في formulas.xlsx حسبها LibreOffice
/// (ci/tools/make_formula_fixture.py)، والمحرك لازم يطابقها كلها. ما يختلف فيه LibreOffice عن إكسل قيمته مكتوبة هنا من وثائق إكسل.
const _excelSays = <int, Object>{
  18: 22, // COUNT لا يعد TRUE/FALSE داخل نطاق
  15: 8120258.75, // SUM يحوّل النص المكتوب مباشرة
  70: FxErr.num,
  120: 870250.25, 121: 'غير موجود', 122: 'جيد', 123: 'جيد جداً', // XLOOKUP
  151: 'أ1TRUE',
  185: '0.',
  201: 53,
};

class _Src implements FxSource {
  _Src([this.cells = const {}]);
  final Map<(int, int), Object?> cells;
  @override
  Object? cell(String? s, int r, int c) => cells[(r, c)];
  @override
  (int, int) bounds(String? s) => (20, 20);
  @override
  bool hasSheet(String n) => false;
  @override
  String? definedName(String n) => n == 'الضريبة' ? '0.15' : null;
  @override
  DateTime get now => DateTime(2026, 12, 31, 18);
}

void main() {
  test('276 معادلة تطابق LibreOffice، وما يختلف فيه يطابق إكسل', () {
    final pkg = XlsxPkg(File('test/fixtures/formulas.xlsx').readAsBytesSync());
    final i = pkg.sheets.indexWhere((s) => s.name == 'معادلات');
    final s = pkg.sheet(i);
    final calc = WorkbookCalc(pkg, live: {i: s});
    final bad = <String>[];
    var n = 0;
    for (final e in s.rows.entries) {
      final x = e.value.cells[0];
      if (x?.formula == null) continue;
      n++;
      final want = _excelSays[e.key + 1] ?? WorkbookCalc.stored(x!);
      final got = calc.value(i, e.key, 0);
      final ok = want is num && got is num ? (want - got).abs() <= math.max(1e-9, want.abs() * 1e-9) : '$want' == '$got' && (want is String) == (got is String);
      if (!ok || calc.kept.contains((i, e.key, 0))) bad.add('${e.key + 1}: =${x!.formula}  المتوقع $want  والناتج $got${calc.kept.contains((i, e.key, 0)) ? ' (غير مدعومة)' : ''}');
    }
    expect(n, greaterThanOrEqualTo(270));
    expect(bad, isEmpty, reason: bad.join('\n'));
  });

  test('سلسلة 30 ألف خلية معكوسة، ودائري، وأوراق متعددة، وأسماء', () {
    final pkg = XlsxPkg(buildStyledXlsx([
      XBuildSheet('أ', [
        ['1']
      ]),
      XBuildSheet('ب', [
        ['5']
      ]),
    ]));
    final s = pkg.sheet(0);
    const n = 30000;
    // كل خلية تعتمد على التي تحتها: أسوأ ترتيب للحساب
    for (var r = 0; r < n; r++) {
      s.set(r, 0, XCell(XKind.num, '', formula: 'A${r + 2}+1'));
    }
    s.set(n, 0, XCell.ofNum(0));
    s.set(0, 2, XCell(XKind.num, '7', formula: 'D1+1'));
    s.set(0, 3, XCell(XKind.num, '9', formula: 'C1+1'));
    s.set(1, 2, XCell(XKind.num, '', formula: 'ب!A1*2+SUM(ب!A:A)'));
    s.set(2, 2, XCell(XKind.num, '3', formula: 'دالة_غريبة(1)'));
    s.set(3, 2, XCell(XKind.num, '', formula: 'C3+1'));
    final w = Stopwatch()..start();
    final c = WorkbookCalc(pkg, live: {0: s});
    c.recalc(0);
    expect(w.elapsedMilliseconds, lessThan(4000));
    expect(s.text(0, 0), '$n');
    expect(s.text(n - 1, 0), '1');
    expect((s.text(0, 2), s.text(0, 3)), ('7', '9'), reason: 'الدائري يبقى كما هو');
    expect(s.text(1, 2), '15');
    expect(s.text(2, 2), '3', reason: 'دالة غير معروفة: لا نكتب رقماً خاطئاً');
    expect(s.text(3, 2), '4');
  });

  test('كتابة خاطئة تُشرح، والأسماء المعرّفة والتاريخ الحالي', () {
    for (final f in ['1+', 'SUM(1', '"أ', '(1+2', 'A1 B1', '1+*2', '{1,2']) {
      expect(formulaProblem(f), isNotNull, reason: f);
    }
    for (final f in ['SUM(A1:B2)', "'ورقة 1'!A1", 'IF(A1>=5;"أ";"ب")', '-A1%', 'A1:A5', r'$A$1', '1.5E+3', '{1,2;3,4}', 'LOG10(5)', 'TAX2023+1']) {
      expect(formulaProblem(f), isNull, reason: f);
    }
    expect(evalFormula('100*الضريبة', _Src()), 15);
    expect(evalFormula('TEXT(NOW(),"yyyy-mm-dd hh:mm")', _Src()), '2026-12-31 18:00');
    expect(evalFormula('SUM(A1:B2)', _Src({(0, 0): 1, (1, 1): 2, (0, 1): 'نص', (1, 0): true})), 3);
    expect(evalFormula('A1&"-"&B1', _Src({(0, 0): 1.50})), '1.5-');
    expect(evalFormula('SUM(A1:A2)', _Src({(0, 0): FxErr.na})), FxErr.na);
    expect(() => evalFormula('مجهول(1)', _Src()), throwsA(isA<FxUnsupported>()));
  });

  test('تنسيقات الأرقام كما يعرضها إكسل', () {
    for (final (v, f, want) in <(num, String, String)>[
      (1234.5, '#,##0', '1,235'),
      (0.5, '#,##0', '1'),
      (0.4, '#', ''),
      (-1234.5, '#,##0.00;[Red]-#,##0.00', '-1,234.50'),
      (-3, '0.0;(0.0);"صفر"', '(3.0)'),
      (0, '0.0;(0.0);"صفر"', 'صفر'),
      (1500000, '#,##0 "د.ع"', '1,500,000 د.ع'),
      (12.3, r'[$$-409]#,##0.00', r'$12.30'),
      (0.1234, '0.00%', '12.34%'),
      (46387, 'dddd d mmmm yyyy', 'Thursday 31 December 2026'),
      (46387, r'[$-2801]dddd d mmmm yyyy', 'الخميس 31 كانون الأول 2026'),
      (46387.7743, 'yyyy/mm/dd h:mm:ss', '2026/12/31 18:34:60'.replaceAll('34:60', '35:00')),
      (0.0208333, 'mm:ss', '30:00'),
      (75, '[<50]"راسب";[<75]"مقبول";"ناجح"', 'ناجح'),
      (49, '[<50]"راسب";[<75]"مقبول";"ناجح"', 'راسب'),
      (1234567, '0.0,,"M"', '1.2M'),
      (5, '0;;', '5'),
      (-5, '0;;', ''),
      (123456789012, 'General', '1.23457E+11'),
      (0.1 + 0.2, 'General', '0.3'),
      (1 / 3, 'General', '0.333333333'),
      (199012345678, '0', '199012345678'),
    ]) {
      expect(formatNumber(v, f), want, reason: '$v ← $f');
    }
    expect(formatColor(-5, '0;[Red]-0'), 'FF0000');
    expect(formatColor(5, '0;[Red]-0'), isNull);
    expect(isDateFormat('yyyy/mm/dd'), isTrue);
    expect(isDateFormat('#,##0 "days"'), isFalse);
    expect(isDateFormat('[h]:mm'), isTrue);
  });
}
