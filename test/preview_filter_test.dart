import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/checker/checker.dart';
import 'package:nexa/core/tables/table_source.dart';
import 'package:nexa/features/checker/preview_screen.dart';

TableFile _t(String name, List<List<String>> rows) =>
    TableFile(name: name, kind: SourceKind.csv, bytes: Uint8List(0), sheets: [TableSheet(name: name, index: 0, rows: rows)]);

void main() {
  // 1001: الاسم مختلف؛ 1002: المحافظة مختلفة؛ 1003: مطابق؛ 1004: المحافظة مختلفة
  final ref = _t('مرجع', [
    ['الرقم الإحصائي', 'الاسم', 'المحافظة'],
    ['1001', 'علي حسين', 'بغداد'],
    ['1002', 'حسن كاظم', 'البصرة'],
    ['1003', 'زيد عادل', 'النجف'],
    ['1004', 'كرار سعد', 'كركوك'],
  ]);
  final file = _t('ملف', [
    ['الرقم الإحصائي', 'الاسم', 'المحافظة'],
    ['1001', 'علي حسن', 'بغداد'],
    ['1002', 'حسن كاظم', 'ميسان'],
    ['1003', 'زيد عادل', 'النجف'],
    ['1004', 'كرار سعد', 'بغداد'],
  ]);

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1366, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final rep = runCheck([ref], [file]);
    final ex = <String>{}, fo = <String>{};
    await tester.pumpWidget(MaterialApp(
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: CheckPreviewScreen(
          report: rep,
          applied: () => {for (final (s, r, d) in selectCorrections(rep, excluded: ex, forced: fo)) cellId(s, r, d)},
          excluded: ex,
          forced: fo,
          onChanged: () {},
          onApply: () async {},
        ),
      ),
    ));
    await tester.pumpAndSettle();
  }

  bool shows(String key) => find.text(key).evaluate().isNotEmpty;

  testWidgets('فرز حقل المحافظة: المختلفة بهذا الحقل بس', (tester) async {
    await open(tester);
    expect(shows('1001') && shows('1002') && shows('1003') && shows('1004'), isTrue);
    // عنوان الحقل الثالث (المحافظة)
    await tester.tap(find.byKey(const Key('col_filter_2')));
    await tester.pumpAndSettle();
    expect(find.text('فرز حقل «المحافظة»'), findsOneWidget);
    await tester.tap(find.byKey(const Key('col_kind_diff')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('col_filter_ok')));
    await tester.pumpAndSettle();
    expect(shows('1002'), isTrue);
    expect(shows('1004'), isTrue);
    expect(shows('1001'), isFalse, reason: '1001 اختلافه بالاسم مو بالمحافظة');
    expect(shows('1003'), isFalse);
    // نمسح الفرز: يرجعون كلهم
    await tester.tap(find.byKey(const Key('preview_clear_fields')));
    await tester.pumpAndSettle();
    expect(shows('1001') && shows('1003'), isTrue);
  });

  testWidgets('فرز حقل بالقيم (مثل الإكسل): بس «بغداد»', (tester) async {
    await open(tester);
    await tester.tap(find.byKey(const Key('preview_field_filter')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pick_field_2')));
    await tester.pumpAndSettle();
    // نلغي تحديد الكل ونختار بغداد
    await tester.tap(find.byKey(const Key('col_values_all')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(CheckboxListTile, 'بغداد'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('col_filter_ok')));
    await tester.pumpAndSettle();
    expect(shows('1001') && shows('1004'), isTrue);
    expect(shows('1002') || shows('1003'), isFalse);
  });

  testWidgets('فرزين سوه: الاسم مختلف + المحافظة مطابقة', (tester) async {
    await open(tester);
    await tester.tap(find.byKey(const Key('col_filter_1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('col_kind_diff')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('col_filter_ok')));
    await tester.pumpAndSettle();
    expect(shows('1001'), isTrue);
    expect(shows('1002') || shows('1003') || shows('1004'), isFalse);
  });
}
