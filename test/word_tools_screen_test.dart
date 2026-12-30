import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/features/word_tools/word_compose_screen.dart';
import 'package:nexa/features/word_tools/word_tools_screen.dart';

void main() {
  testWidgets('قسم وورد: كل الأدوات بمجموعاتها مع شرح لكل أداة', (t) async {
    t.view.physicalSize = const Size(1300, 4700);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(const MaterialApp(home: Directionality(textDirection: TextDirection.rtl, child: WordToolsScreen())));
    await t.pump();
    expect(t.takeException(), isNull);
    final all = [for (final (_, tools) in wordToolGroups) ...tools];
    expect(all.length, 19);
    expect(all.map((x) => x.id).toSet().length, all.length);
    for (final x in all) {
      expect(find.byKey(Key('wordtool_${x.id}')), findsOneWidget, reason: x.title);
      expect(find.text(x.help), findsOneWidget, reason: 'شرح «${x.title}»');
    }
  });

  testWidgets('إنشاء مستند: إضافة فقرة وعنوان ثم تراجع وحذف', (t) async {
    await t.pumpWidget(const MaterialApp(home: Directionality(textDirection: TextDirection.rtl, child: WordComposeScreen())));
    await t.tap(find.byKey(const Key('compose_add_para')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('block_text')), 'فقرة الاختبار');
    await t.tap(find.byKey(const Key('compose_ok')));
    await t.pumpAndSettle();
    expect(find.text('فقرة الاختبار'), findsOneWidget);
    await t.tap(find.byKey(const Key('compose_add_heading')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('block_text')), 'عنوان الاختبار');
    await t.tap(find.byKey(const Key('compose_ok')));
    await t.pumpAndSettle();
    expect(find.text('عنوان 1: عنوان الاختبار'), findsOneWidget);
    await t.tap(find.byKey(const Key('compose_undo')));
    await t.pump();
    expect(find.text('عنوان 1: عنوان الاختبار'), findsNothing);
    expect(find.text('فقرة الاختبار'), findsOneWidget);
    await t.tap(find.byKey(const Key('compose_add_break')));
    await t.pump();
    await t.tap(find.byKey(const Key('compose_add_break')));
    await t.pump();
    expect(t.takeException(), isNull, reason: 'صفحتان جديدتان متتاليتان بلا تعارض مفاتيح');
    expect(find.text('صفحة جديدة'), findsWidgets);
  });
}
