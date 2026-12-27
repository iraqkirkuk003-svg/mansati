import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/archive_text.dart';
import 'package:nexa/core/archive/folder_refs.dart';
import 'package:nexa/features/archive/archive_ctx.dart';
import 'package:nexa/features/archive/manual_doc_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// شاشة «وثيقة بالكتابة»: الاضبارة من المرجع تنعمل وحدها، والجديدة تسأل اسمها وقسمها،
/// والوثيقة تترحّل والشاشة تبقى للجاية. أسماء وهمية.
void main() {
  late Directory tmp;
  setUpAll(() {
    tmp = Directory.systemTemp.createTempSync('manual_ui');
    for (final ch in ['plugins.flutter.io/path_provider', 'plugins.flutter.io/path_provider_windows']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(ch), (call) async => tmp.path);
    }
  });

  Future<void> until(WidgetTester t, bool Function() ok, {int max = 150}) async {
    for (var i = 0; i < max && !ok(); i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('من المرجع ← حفظ وترحيل، وبعدها اضبارة جديدة بقسم جديد', (t) async {
    t.view.physicalSize = const Size(412, 1400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({});
    final ctx = (await t.runAsync(() async {
      final root = Directory('${tmp.path}/أرشيف')..createSync(recursive: true);
      final s = await ArchiveStore.open(root);
      s.ownUnit = 'الفوج التجريبي الأول';
      final y = s.addYear(2026);
      s.addSection(y.id, 'الإدارة');
      setFolderRefs(s, 'التدريب', [FolderRef('الدورات', '8/1')]);
      await s.save();
      return ArchiveCtx.open(root.path);
    }))!;
    final s = ctx.store;
    await t.pumpWidget(MaterialApp(home: ManualDocScreen(ctx: ctx, yearId: s.years.single.id)));
    await t.pumpAndSettle();

    // ناقص: ما ينحفظ
    await t.tap(find.byKey(const Key('manual_save')));
    await t.pump();
    expect(find.textContaining('اكتب: رقم الوثيقة'), findsOneWidget);

    await t.enterText(find.byKey(const Key('manual_number')), '١٢٣');
    await t.enterText(find.byKey(const Key('manual_date')), '27/12/2026');
    await t.enterText(find.byKey(const Key('manual_unit')), 'اللواء التجريبي السابع');
    await t.enterText(find.byKey(const Key('manual_subject')), 'طلب دورة تجريبي');
    await t.enterText(find.byKey(const Key('manual_fileref')), '٨/١');
    await t.pump();
    expect(find.byKey(const Key('manual_target_ref')), findsOneWidget);
    expect(find.textContaining('«الدورات» بقسم «التدريب»'), findsOneWidget);

    await t.tap(find.byKey(const Key('manual_save')));
    await until(t, () => find.byKey(const Key('manual_result')).evaluate().isNotEmpty);
    expect(find.textContaining('✅ الوثيقة'), findsOneWidget);
    expect(find.textContaining('ترحّلت للنماذج'), findsOneWidget);
    final d = s.docs.single;
    expect((d.pages.isEmpty, d.status, d.date), (true, DocStatus.approved, '2026/12/27'));
    expect(s.sectionOf(s.folderOf(d)).name, 'التدريب');
    // الشاشة تبقى للجاية: الرقم والموضوع فرغوا، والاضبارة بقت (وهسه موجودة)
    expect(find.widgetWithText(TextField, '١٢٣'), findsNothing);
    expect(find.byKey(const Key('manual_target_found')), findsOneWidget);

    // الثانية: رقم اضبارة ماكو بالأرشيف ولا بالمرجع → يسأل الاسم والقسم
    await t.enterText(find.byKey(const Key('manual_number')), '124');
    await t.enterText(find.byKey(const Key('manual_subject')), 'طلب مواد تجريبي');
    await t.enterText(find.byKey(const Key('manual_fileref')), '99/3');
    await t.pump();
    expect(find.byKey(const Key('manual_target_new')), findsOneWidget);
    await t.tap(find.byKey(const Key('manual_save')));
    await t.pump();
    expect(find.textContaining('مو موجودة: اكتب اسمها'), findsOneWidget, reason: 'التنبيه');
    expect(s.docs.length, 1, reason: 'ما انحفظت بلا اسم');
    await t.enterText(find.byKey(const Key('manual_folder_name')), 'المخازن');
    await t.tap(find.byKey(const Key('manual_sec_new')));
    await t.pump();
    await t.enterText(find.byKey(const Key('manual_new_section')), 'التجهيز');
    await t.tap(find.byKey(const Key('manual_save')));
    await until(t, () => s.docs.length == 2 && find.textContaining('«المخازن»').evaluate().isNotEmpty);
    final d2 = s.docs.firstWhere((x) => x.number == '124');
    final f2 = s.folderOf(d2);
    expect((f2.name, numberKey(f2.number), s.sectionOf(f2).name), ('المخازن', numberKey('99/3'), 'التجهيز'));
    expect(d2.status, DocStatus.approved);
    expect(find.textContaining('اضبارة جديدة «المخازن»'), findsOneWidget);
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(seconds: 1));
    }
  });
}
