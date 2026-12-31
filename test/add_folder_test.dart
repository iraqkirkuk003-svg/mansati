import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/archive_text.dart';
import 'package:nexa/core/archive/folder_refs.dart';
import 'package:nexa/features/archive/add_folder_dialog.dart';
import 'package:nexa/features/archive/archive_ctx.dart';
import 'package:nexa/features/archive/folder_rename_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// إضافة إضبارة وتعديلها: الرقم والاسم معاً، ورقم مكان الاسم لا يُقبل (طلب عباس 31 ديسمبر 2026). بيانات وهمية.
void main() {
  Finder k(String x) => find.byKey(Key(x));
  bool has(Finder f) => f.evaluate().isNotEmpty;

  test('الاسم الحقيقي: حروف، لا رقم ولا «غير مسماة»', () {
    expect([for (final x in ['٣/١', '1/47', ' ', unnamedFolder, 'عام', 'نقل ٢']) isUnnamedFolder(x)], [true, true, true, true, false, false]);
    expect(folderNameProblem('عام'), isNull);
  });

  testWidgets('النافذة: الاثنان مطلوبان، والمرجع يكتب الاسم، والمكرر يُرفض بسبب واضح', (t) async {
    t.view.physicalSize = const Size(412, 915);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final s = (await t.runAsync(() => ArchiveStore.open(Directory.systemTemp.createTempSync('add_folder'))))!;
    final y = s.addYear(2027), sec = s.addSection(y.id, 'الحركات');
    s.addFolder(sec.id, 'الواجبات', '٣/٢');
    setFolderRefs(s, 'الحركات', [FolderRef('الدوريات', '٣/٥')]);
    (String, String)? got;
    await t.pumpWidget(MaterialApp(
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: Builder(builder: (c) => Scaffold(body: TextButton(onPressed: () async => got = await askNewFolder(c, s, sec), child: const Text('فتح')))),
      ),
    ));
    await t.tap(find.text('فتح'));
    await t.pumpAndSettle();
    String box(String key) => t.widget<TextField>(k(key)).controller!.text;
    expect(box('add_folder_key'), '3', reason: 'مفتاح القسم مكتوب');
    await t.tap(k('add_folder_ok'));
    await t.pump();
    expect((has(k('add_folder_number_error')), has(find.text('اكتب اسم الإضبارة'))), (true, true));
    await t.enterText(k('add_folder_no'), '2');
    await t.pump();
    expect(find.textContaining('مستخدم لـ «الواجبات»'), findsOneWidget);
    await t.enterText(k('add_folder_no'), '5');
    await t.pump();
    expect(box('add_folder_name'), 'الدوريات', reason: 'من المرجع');
    await t.enterText(k('add_folder_no'), '1');
    await t.pump();
    expect(box('add_folder_name'), '');
    await t.enterText(k('add_folder_name'), '٣/١');
    await t.tap(k('add_folder_ok'));
    await t.pump();
    expect((got, has(find.textContaining('هذا رقم وليس اسماً'))), (null, true));
    await t.enterText(k('add_folder_name'), 'الموقف اليومي');
    await t.tap(k('add_folder_ok'));
    await t.pumpAndSettle();
    expect(got, ('3/1', 'الموقف اليومي'));
    expect(t.takeException(), isNull);
  });

  testWidgets('تعديل إضبارة اسمها رقم: الخانة فارغة وتطلب اسماً، وبعد التسمية تُضاف إلى المرجع', (t) async {
    t.view.physicalSize = const Size(412, 915);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final docs = Directory.systemTemp.createTempSync('rename_ui');
    for (final ch in ['plugins.flutter.io/path_provider', 'plugins.flutter.io/path_provider_windows']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(ch), (_) async => docs.path);
    }
    SharedPreferences.setMockInitialValues({});
    addTearDown(ArchiveCtx.close);
    final c = (await t.runAsync(() async {
      final c = await ArchiveCtx.open('${docs.path}${Platform.pathSeparator}الأرشفة والترحيل');
      final s = c.store;
      s.addFolder(s.addSection(s.addYear(2027).id, 'الحركات').id, 'مؤقت', '٣/١').name = '٣/١'; // نافذة الإصدارات السابقة كانت تسمح به
      await c.commit();
      return c;
    }))!;
    final f = c.store.folders.single;
    await t.pumpWidget(MaterialApp(
      home: Directionality(textDirection: TextDirection.rtl, child: Builder(builder: (x) => Scaffold(body: TextButton(onPressed: () => renameFolderEverywhere(x, c, f), child: const Text('فتح'))))),
    ));
    await t.tap(find.text('فتح'));
    await t.pumpAndSettle();
    expect(t.widget<TextField>(k('rename_name')).controller!.text, '');
    await t.tap(k('rename_ok'));
    await t.pump();
    expect(find.text('اكتب اسم الإضبارة'), findsWidgets);
    await t.enterText(k('rename_name'), 'الموقف اليومي');
    await t.tap(k('rename_ok'));
    for (var i = 0; i < 400 && (f.name != 'الموقف اليومي' || folderRefsFor(c.store, 'الحركات').isEmpty); i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump(const Duration(milliseconds: 50));
    }
    expect((f.name, numberKey(f.number)), ('الموقف اليومي', '3/1'));
    expect([for (final r in folderRefsFor(c.store, 'الحركات')) (r.name, numberKey(r.number))], [('الموقف اليومي', '3/1')]);
    for (var i = 0; i < 40; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump(const Duration(milliseconds: 100));
    }
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  });
}
