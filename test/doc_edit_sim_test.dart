import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/archive_text.dart';
import 'package:nexa/core/archive/manual_doc.dart';
import 'package:nexa/core/tables/table_source.dart';
import 'package:nexa/features/archive/archive_ctx.dart';
import 'package:nexa/features/archive/doc_screen.dart';
import 'package:nexa/features/archive/forms_delete_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// محاكاة كاملة على وثيقة بالكتابة من شاشتها: تعديل الرقم والتاريخ والموضوع والوحدة (كل النماذج تتحدث)،
/// الحقل اللازم ما ينفرغ، رقم اضبارة ثانية = نقل، الإرجاع للمراجعة يطلّعها من النماذج، والحذف.
/// وتفريغ نموذج معين (الواردة بس / صنف). كل البيانات وهمية.
void main() {
  late Directory tmp;
  setUpAll(() {
    tmp = Directory.systemTemp.createTempSync('doc_edit');
    for (final ch in ['plugins.flutter.io/path_provider', 'plugins.flutter.io/path_provider_windows']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(ch), (call) async => tmp.path);
    }
  });

  /// كل دورة تُكمل خطوة قرص واحدة (زمن الاختبار وهمي)، وحفظ كتاب واحد نحو مئة خطوة: الحد واسع حتى لا يسقط على جهاز مزدحم.
  Future<void> until(WidgetTester t, bool Function() ok, {int max = 900}) async {
    for (var i = 0; i < max && !ok(); i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  /// صفوف كل ملفات النماذج (xlsx) بمجلد الاضبارة على القرص، كل صف نص واحد بأرقام إنجليزية
  List<String> rowsOf(ArchiveStore s, ArchiveFolder f) {
    final dir = Directory('${s.root.path}${Platform.pathSeparator}${s.folderPath(f)}');
    if (!dir.existsSync()) return const [];
    return [
      for (final file in dir.listSync().whereType<File>().where((x) => x.path.endsWith('.xlsx')))
        for (final sh in loadTableFile('r.xlsx', file.readAsBytesSync()).sheets)
          for (final r in sh.rows) westernDigits(plainNumber(r.join(' | '))),
    ];
  }

  /// صفوف سجلات أرقام الكتب (الصادرة/الواردة) للقسم
  List<String> booksOf(ArchiveStore s) => [
        for (final file in s.root.listSync(recursive: true).whereType<File>().where((x) => x.path.contains('سجل أرقام الكتب') && x.path.endsWith('.xlsx')))
          for (final sh in loadTableFile('r.xlsx', file.readAsBytesSync()).sheets)
            for (final r in sh.rows) westernDigits(plainNumber(r.join(' | '))),
      ];

  Future<void> tapKey(WidgetTester t, String k) async {
    // العملية السابقة تكمل حفظها (مؤشر الانتظار يختفي) مثل ما المستخدم ينتظر
    await until(t, () => find.byType(LinearProgressIndicator).evaluate().isEmpty);
    await t.pump(); // الاقتراحات تحت الخانة تظهر بعد الكتابة فتُنزل الأزرار
    if (find.byKey(Key(k)).evaluate().isEmpty) {
      await t.scrollUntilVisible(find.byKey(Key(k)), 200, scrollable: find.descendant(of: find.byKey(const Key('archive_doc_form')), matching: find.byType(Scrollable)).first);
    }
    await t.ensureVisible(find.byKey(Key(k)));
    await t.pumpAndSettle();
    await t.tap(find.byKey(Key(k)));
    await t.pump();
  }

  Future<void> save(WidgetTester t, ArchiveCtx ctx) async {
    await tapKey(t, 'archive_approve');
    await until(t, () => find.textContaining('حُفظ التعديل').evaluate().isNotEmpty || find.textContaining('لا يجوز أن يكون').evaluate().isNotEmpty);
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await t.pump();
  }

  Future<void> clearSnacks(WidgetTester t) async {
    // نافذة الانتظار تبقى حتى تُكتب النماذج على القرص
    await until(t, () => find.byWidgetPredicate((w) => w is ProgressIndicator).evaluate().isEmpty);
    expect(find.byWidgetPredicate((w) => w is ProgressIndicator), findsNothing, reason: 'الحفظ لم ينتهِ خلال دقيقة ونصف');
    ScaffoldMessenger.of(t.element(find.byType(Scaffold).last)).clearSnackBars();
    await t.pumpAndSettle();
  }

  testWidgets('تعديل كل حقل ← كل النماذج تتحدث؛ الفارغ يرفض؛ نقل لاضبارة ثانية؛ إرجاع؛ حذف', (t) async {
    t.view.physicalSize = const Size(412, 915);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({});
    final ctx = (await t.runAsync(() async {
      final root = Directory('${tmp.path}/أرشيف')..createSync(recursive: true);
      final s = await ArchiveStore.open(root);
      s.ownUnit = 'الفوج التجريبي الأول';
      final y = s.addYear(2026);
      final sec = s.addSection(y.id, 'الإدارة');
      final a = s.addFolder(sec.id, 'التعاميم', '45/2');
      s.addFolder(sec.id, 'الإجازات', '46/1');
      await addManualDoc(s, a, DocKind.incoming, number: '9001', date: '2026/12/05', subject: 'موضوع اصلي تجريبي', unit: 'اللواء التجريبي');
      await addManualDoc(s, a, DocKind.incoming, number: '9002', date: '2026/12/06', subject: 'كتاب ثاني تجريبي', unit: 'اللواء التجريبي');
      await s.save();
      final c = await ArchiveCtx.open(root.path);
      await c.commit(registers: c.store.folders);
      return c;
    }))!;
    final s = ctx.store;
    final a = s.folders.firstWhere((f) => f.number == '45/2');
    final b = s.folders.firstWhere((f) => f.number == '46/1');
    final d = s.docs.firstWhere((x) => x.number == '9001');
    expect(rowsOf(s, a).any((r) => r.contains('9001') && r.contains('موضوع اصلي تجريبي')), isTrue);

    await t.pumpWidget(MaterialApp(home: Builder(builder: (c) => Scaffold(body: Center(child: FilledButton(
      key: const Key('open'),
      onPressed: () => Navigator.push(c, MaterialPageRoute<void>(builder: (_) => DocScreen(ctx: ctx, doc: d))),
      child: const Text('افتح'),
    ))))));
    await t.tap(find.byKey(const Key('open')));
    await t.pumpAndSettle();

    // الشاشة مرتبة: شريط صغير بدل المساحة الفارغة، وبلا أزرار الصورة
    expect(find.byKey(const Key('archive_doc_no_image')), findsOneWidget);
    expect(find.byKey(const Key('archive_teach')), findsNothing);
    expect(find.byKey(const Key('archive_read')), findsNothing);
    expect(find.text('PDF'), findsNothing);
    expect(find.text('حفظ التعديل'), findsOneWidget);

    // ١) الرقم
    await t.enterText(find.byKey(const Key('archive_field_number')), '9101');
    await save(t, ctx);
    expect(d.number, '9101');
    var rows = rowsOf(s, a);
    expect(rows.any((r) => r.contains('9101')), isTrue, reason: 'الرقم الجديد بسجل الترحيل');
    expect(rows.any((r) => r.contains('9001')), isFalse, reason: 'القديم انمسح');
    expect(booksOf(s).any((r) => r.contains('9101')), isTrue, reason: 'وبسجل أرقام الكتب');
    expect(booksOf(s).any((r) => r.contains('9001')), isFalse);
    await clearSnacks(t);

    // ٢) التاريخ
    await t.enterText(find.byKey(const Key('archive_field_date')), '7/11/2026');
    await save(t, ctx);
    expect(d.date, '2026/11/07');
    expect(rowsOf(s, a).firstWhere((r) => r.contains('9101')), contains('2026/11/07'));
    await clearSnacks(t);

    // ٣) الموضوع
    await t.enterText(find.byKey(const Key('archive_field_subject')), 'موضوع معدل تجريبي');
    await save(t, ctx);
    rows = rowsOf(s, a);
    expect(rows.any((r) => r.contains('موضوع معدل تجريبي')), isTrue);
    expect(rows.any((r) => r.contains('موضوع اصلي تجريبي')), isFalse);
    await clearSnacks(t);

    // ٤) الوحدة
    await t.enterText(find.byKey(const Key('archive_field_unit')), 'الفرقة التجريبية الخامسة');
    await save(t, ctx);
    expect(rowsOf(s, a).firstWhere((r) => r.contains('9101')), contains('الفرقة التجريبية الخامسة'));
    await clearSnacks(t);

    // ٥) حقل لازم فارغ: يرفض وما يتغير شي
    await t.enterText(find.byKey(const Key('archive_field_subject')), '');
    await save(t, ctx);
    expect(find.textContaining('لا يجوز أن يكون الموضوع فارغاً'), findsOneWidget);
    expect(d.subject, 'موضوع معدل تجريبي');
    expect(rowsOf(s, a).any((r) => r.contains('موضوع معدل تجريبي')), isTrue);
    await t.enterText(find.byKey(const Key('archive_field_subject')), 'موضوع معدل تجريبي');
    await clearSnacks(t);

    // ٦) رقم اضبارة ثانية: يسأل وينقلها، تطلع من سجل الأولى وتدخل سجل الثانية
    await t.enterText(find.byKey(const Key('archive_field_fileRef')), '٤٦/١');
    await tapKey(t, 'archive_approve');
    await until(t, () => find.byKey(const Key('archive_move_yes')).evaluate().isNotEmpty);
    expect(find.textContaining('«الإجازات»'), findsWidgets);
    await t.tap(find.byKey(const Key('archive_move_yes')));
    await until(t, () => find.textContaining('نُقلت إلى إضبارة').evaluate().isNotEmpty);
    expect(s.folderOf(d), b);
    expect(rowsOf(s, a).any((r) => r.contains('9101')), isFalse);
    expect(rowsOf(s, a).any((r) => r.contains('9002')), isTrue, reason: 'الوثيقة الثانية تبقى');
    expect(rowsOf(s, b).any((r) => r.contains('9101')), isTrue);
    await clearSnacks(t);

    // ٧) الإرجاع للمراجعة: تطلع من كل النماذج وتبقى بالأرشيف
    await tapKey(t, 'archive_unapprove');
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('archive_unapprove_ok')));
    await until(t, () => d.status == DocStatus.pending && !rowsOf(s, b).any((r) => r.contains('9101')) && !booksOf(s).any((r) => r.contains('9101')));
    expect(d.status, DocStatus.pending);
    expect(d.isDeleted, isFalse);
    expect(rowsOf(s, b).any((r) => r.contains('9101')), isFalse);
    expect(booksOf(s).any((r) => r.contains('9101')), isFalse);
    await until(t, () => find.text('اعتماد وترحيل').evaluate().isNotEmpty);
    expect(find.text('اعتماد وترحيل'), findsOneWidget, reason: 'الوثيقة رجعت جديدة');

    // ٨) الحذف
    await tapKey(t, 'archive_delete');
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('archive_delete_ok')));
    await until(t, () => find.byKey(const Key('open')).evaluate().isNotEmpty);
    expect(d.isDeleted, isTrue);
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(seconds: 1));
    }
  });

  testWidgets('تفريغ نموذج معين: الواردة بس بالاضبارة، والصادرة تبقى؛ وصنف وحده', (t) async {
    t.view.physicalSize = const Size(412, 1600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({});
    final ctx = (await t.runAsync(() async {
      final root = Directory('${tmp.path}/أرشيف2')..createSync(recursive: true);
      final s = await ArchiveStore.open(root);
      s.ownUnit = 'الفوج التجريبي الأول';
      final y = s.addYear(2026);
      final a = s.addFolder(s.addSection(y.id, 'الإدارة').id, 'التعاميم', '45/2');
      await addManualDoc(s, a, DocKind.incoming, number: '5001', date: '2026/12/01', subject: 'وارد تجريبي', unit: 'اللواء التجريبي');
      await addManualDoc(s, a, DocKind.outgoing, number: '5002', date: '2026/12/02', subject: 'صادر تجريبي');
      final g = (await addManualDoc(s, a, DocKind.outgoing, number: '5003', date: '2026/12/03', subject: 'صادر صنف ب')).doc;
      s.setGrade(g, 'ب');
      await s.save();
      final c = await ArchiveCtx.open(root.path);
      await c.commit(registers: c.store.folders);
      return c;
    }))!;
    final s = ctx.store;
    final a = s.folders.single;
    expect(docsToClear(s, yearId: s.years.single.id, grade: 'ب').map((d) => d.number), ['5003']);

    await t.pumpWidget(MaterialApp(home: FormsDeleteScreen(ctx: ctx, yearId: s.years.single.id, folder: a)));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('forms_kind_in')));
    await t.pump();
    expect(find.text('إفراغ: وثيقة واحدة (1 في النماذج)'), findsOneWidget);
    await t.ensureVisible(find.byKey(const Key('forms_clear')));
    await t.tap(find.byKey(const Key('forms_clear')));
    await t.pumpAndSettle();
    expect(find.textContaining('(واردة فقط)'), findsOneWidget);
    await t.tap(find.byKey(const Key('forms_delete_ok')));
    await until(t, () => !rowsOf(s, a).any((r) => r.contains('5001')));
    final rows = rowsOf(s, a);
    expect(rows.any((r) => r.contains('5001')), isFalse, reason: 'الواردة انمسحت');
    expect(rows.any((r) => r.contains('5002')), isTrue, reason: 'الصادرة بقت');
    expect(booksOf(s).any((r) => r.contains('5002')), isTrue);
    expect(s.docs.where((d) => !d.isDeleted).map((d) => d.number).toSet(), {'5002', '5003'});
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(seconds: 1));
    }
  });
}
